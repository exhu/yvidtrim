/**
 * checkbox_view.d - View and controller of a checkbox built as a widget tree:
 *
 *     root      ViewComponent, ViewArguments, Focus, flex row; optional
 *      |          PressState for the pressed look
 *      |- box      Background, Border; the check mark icon is set here
 *      |- label    TextLabel
 *      `- tapArea  optional, sends `CheckboxEvents.activate`
 *
 * `activate` (click or key) is renamed to `press` at the root. The controller
 * answers `press` with `toggled` sent from the root, which
 * `ViewArguments.events` maps to the user's event. The app then changes the
 * `CheckboxModel`, and the view shows it.
 *
 * Not used by `CheckboxBuilder` yet (see `documentation/composite-widget.md`).
 */
module yguilib.controls.checkbox_view;

import yguilib.controller : HandleResult;
import yguilib.controls.checkbox_model : CheckboxModel;
import yguilib.controls.internal.common : applyWidgetInputEnabled,
  registerWidgetViewPair;
import yguilib.controls.internal.composite_view : ensureViewWidgetRegistered,
  findEntry, findOwningView;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventId;
import yguilib.model : ModelTracker;
import yguilib.style : CheckboxStyle, CheckmarkStyle;
import yguilib.uisystem : UiSystem;
import yguilib.widgets.drawing_comp : applyBgAndBorderColors, TextLabel;
import yguilib.widgets.icon_comp : IconComponent, VectorIcon;
import yguilib.widgets.widget : isEffectivelyEnabled, ViewArguments, Widget,
  WidgetUpdateScope;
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
  /// root without payload; the model is not changed yet.
  EventId toggled;
}

/// WidgetView showing the `CheckboxModel` of each bound checkbox.
final class CheckboxWidgetView : WidgetViewBase {
  override void unregisterViewWidget(Widget viewWidget) {
    entries.remove(viewWidget);
    super.unregisterViewWidget(viewWidget);
  }

  override bool update() {
    bool changed = false;
    foreach (e; entries) {
      changed = e.sync() || changed;
    }
    return changed;
  }

package(yguilib):
  /**
   * Shows the model argument `checkboxModelParam` of `root` in `box` and
   * `label`, now and on every `update()`. `root` must be built with its
   * `ViewArguments`; `label` needs a `TextLabel`.
   */
  void bindCheckbox(
    Widget root,
    Widget box,
    Widget label,
    in CheckboxStyle style
  ) {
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
        ViewAppEventBuilder(fEvents.toggled)
          .widget(root)
          .viewWidget(root)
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
    fTracker = ModelTracker!CheckboxModel(model);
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
    fMark = checkmarkFromStyle(style);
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
  }

  /// Applies the model, the enabled state of the ancestors and the press state
  /// to the widgets. Returns true if something changed.
  bool sync() {
    const CheckboxModel m = fTracker.getModel();
    if (fTracker.update()) {
      applyWidgetInputEnabled(fRoot, m.getEnabled());
    }
    const bool checked = m.getChecked();
    const bool enabled = isEffectivelyEnabled(fRoot);
    const press = fRoot.components.pressState;
    const bool pressed = press !is null && press.isPressed();
    if (fApplied && checked == fChecked && enabled == fEnabled &&
        pressed == fPressed) {
      return false;
    }
    fApplied = true;
    fChecked = checked;
    fEnabled = enabled;
    fPressed = pressed;
    applyLook();
    return true;
  }

private:
  ModelTracker!CheckboxModel fTracker;
  CheckboxStyle fStyle;
  VectorIcon fMark;
  Widget fRoot;
  Widget fBox;
  Widget fLabel;
  /// False until the state below is shown by the widgets.
  bool fApplied = false;
  bool fChecked;
  bool fEnabled;
  bool fPressed;

  void applyLook() {
    if (fEnabled) {
      applyBgAndBorderColors(
        fBox,
        fPressed
          ? fStyle.pressedBoxBg
          : (fChecked ? fStyle.checkedBoxBg : fStyle.boxBg),
        fChecked ? fStyle.checkedBoxBorder : fStyle.boxBorder
      );
    } else {
      applyBgAndBorderColors(
        fBox, fStyle.disabledBoxBg, fStyle.disabledBoxBorder
      );
    }
    fBox.components.icon.setIcon(fChecked ? fMark : VectorIcon.init);
    fBox.components.textLabel.color =
      fEnabled ? fStyle.checkColor : fStyle.disabledCheckColor;
    fBox.update(WidgetUpdateScope.visuals);
    fLabel.components.textLabel.color =
      fEnabled ? fStyle.textColor : fStyle.disabledTextColor;
    fLabel.update(WidgetUpdateScope.visuals);
  }
}

/// Returns the check mark of a box with `style`. Icons are drawn inside the
/// border, while `CheckmarkStyle` is relative to the whole box.
VectorIcon checkmarkFromStyle(in CheckboxStyle style) {
  import std.format : format;
  import yguilib.render.render_types : PointF;

  const float inner = style.boxSize - style.borderWidth * 2.0f;
  assert(inner > 0.0f, "checkbox border leaves no room for the mark");
  enum mark = CheckmarkStyle.init;
  string inIcon(in PointF p) {
    return format!"%.3f %.3f"(
      p.x * style.boxSize - style.borderWidth,
      p.y * style.boxSize - style.borderWidth
    );
  }
  const string path = "M" ~ inIcon(mark.start) ~ "L" ~ inIcon(mark.corner) ~
    "L" ~ inIcon(mark.end);
  return VectorIcon("", path, inner);
}

version (unittest) {
  import yguilib.controls.checkbox_model : CheckboxStateModel;
  import yguilib.events.event_id : EventIdMap;
  import yguilib.events.keyboard : Keycode, Scancode;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.render.render_types : RectF;
  import yguilib.widgets.builder : WidgetBuilder;
  import yguilib.widgets.input_comp : PressState;
  import yguilib.widgets.internal.input_system : InputSystem;
  import yguilib.widgets.internal.key_activation_system : KeyActivationSystem;
  import yguilib.widgets.system : WidgetSystemContext;
  import yguilib.widgets.visible : VisibleWidget;
  import yguilib.widgets.widget : ViewComponent;
  import yguilib.widgets.widget_view : findWidgetView;

  /// A hand-built checkbox tree with its registered controller.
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

    this() {
      ui = new UiSystemImpl(null);
      ctrl = registerCheckbox(ui);
      view = findWidgetView!CheckboxWidgetView(ui, checkboxWidgetViewName);
      events = ui.getEvents().set!CheckboxEvents();
      userToggled = ui.getEvents().register("test.userToggled");
      panel = ui.makeWidget();
      panel.rect = RectF(0, 0, 200, 100);
      model = new CheckboxStateModel();
      root = makeCheckbox(model, userToggled);
    }

    /// `mapped` null leaves `toggled` unmapped.
    Widget makeCheckbox(CheckboxStateModel m, EventId mapped) {
      EventIdMap renames;
      renames.set(events.activate, events.press);
      auto b = WidgetBuilder.make(ui).name("cb").parent(panel)
        .rect(RectF(0, 0, 100, 26))
        .viewEvents(renames)
        .viewName(checkboxWidgetViewName)
        .declareEvent(events.toggled)
        .declareModel(
          checkboxModelParam, ui.getModels().idFromType!CheckboxModel()
        )
        .argModel(checkboxModelParam, m)
        .focus(false)
        .component(new PressState())
        .onActivate(events.activate)
        .flexRow()
        .child((WidgetBuilder c) {
          c.name("cbBox").roundBg(style.boxBg).roundBorder(style.boxBorder);
        })
        .child((WidgetBuilder c) { c.name("cbLabel").text("Caption"); })
        .child((WidgetBuilder c) {
          c.name("cbTapArea").onClick(events.activate);
        });
      if (!mapped.isNull) {
        b.argEvent(events.toggled, mapped);
      }
      Widget w = b.build();
      view.bindCheckbox(w, boxOf(w), labelOf(w), style);
      return w;
    }

    static Widget boxOf(Widget w) {
      return w.getChildren()[0];
    }

    static Widget labelOf(Widget w) {
      return w.getChildren()[1];
    }

    static bool hasMark(Widget w) {
      return boxOf(w).components.icon.getStrokePath() !is null;
    }

    /// Presses and releases the primary button on the tap area of `w`.
    void click(Widget w) {
      auto sys = new InputSystem(ui);
      WidgetSystemContext ctx;
      ctx.host = ui;
      ctx.visibleWidgets = [
        VisibleWidget(w.getChildren()[2], w.rect, false, RectF.init),
      ];
      foreach (kind; [
        AppEvent.Kind.mouseButtonDown, AppEvent.Kind.mouseButtonUp
      ]) {
        sys.handleEvent(AppEvent.mouseEvent(
          kind, AppEvent.MouseData(1, 10, 10, 0, 0, 0, 1, true, 1)
        ), ctx);
      }
    }

    /// Focuses `w` and presses and releases Enter.
    void pressEnter(Widget w) {
      ui.focusWidget(w);
      auto sys = new KeyActivationSystem();
      sys.onRegister(ui);
      WidgetSystemContext ctx;
      ctx.host = ui;
      foreach (kind; [AppEvent.Kind.keyDown, AppEvent.Kind.keyUp]) {
        sys.handleCaptureEvent(AppEvent.keyEvent(kind, AppEvent.KeyData(
          1, Keycode.return_, Scancode.return_, 0, false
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
  assert(!f.view.update());

  f.model.setChecked(true);
  assert(f.ctrl.updateView());
  assert(box.components.background.color == f.style.checkedBoxBg);
  assert(box.components.border.color == f.style.checkedBoxBorder);
  assert(box.components.textLabel.color == f.style.checkColor);
  assert(f.hasMark(f.root));
  assert(!f.view.update());

  f.model.setChecked(false);
  assert(f.view.update());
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
  assert(evs.length == 1 && evs[0].getView().id == f.events.toggled);
  assert(evs[0].getView().widget is plain);
}

// Disabled by the model or by an ancestor: disabled look, no events.
unittest {
  auto f = new CheckboxFixture();
  f.model.setChecked(true);
  f.view.update();

  void checkDisabled() {
    assert(f.view.update());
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
  assert(f.view.update() && f.root.inputEnabled);

  // Disabled between the click and its delivery.
  f.click(f.root);
  f.panel.inputEnabled = false;
  assert(f.pump().length == 0);

  checkDisabled();
  f.panel.inputEnabled = true;
  assert(f.view.update());
  assert(f.labelOf(f.root).components.textLabel.color == f.style.textColor);
}

// Checkboxes are independent; a released one is forgotten.
unittest {
  auto f = new CheckboxFixture();
  auto otherModel = new CheckboxStateModel();
  Widget other = f.makeCheckbox(otherModel, f.userToggled);
  otherModel.setChecked(true);
  assert(f.view.update());
  assert(f.hasMark(other) && !f.hasMark(f.root));

  f.ui.releaseWidget(other);
  assert(!f.view.isBound(other) && !f.view.isWidgetRegistered(other));
  assert(f.view.isBound(f.root));
  otherModel.setChecked(false);
  assert(!f.view.update());
}

// The pressed look replaces the box fill only, and not while disabled.
unittest {
  auto f = new CheckboxFixture();
  Widget box = f.boxOf(f.root);
  f.model.setChecked(true);
  f.view.update();

  f.root.components.pressState.byMouse = true;
  assert(f.view.update() && !f.view.update());
  assert(box.components.background.color == f.style.pressedBoxBg);
  assert(box.components.border.color == f.style.checkedBoxBorder);
  assert(f.hasMark(f.root));

  f.model.setEnabled(false);
  assert(f.view.update());
  assert(box.components.background.color == f.style.disabledBoxBg);
  f.model.setEnabled(true);
  f.root.components.pressState.byMouse = false;
  assert(f.view.update());
  assert(box.components.background.color == f.style.checkedBoxBg);
}
