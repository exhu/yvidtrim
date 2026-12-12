/**
 * textlabel_controller.d - Page 2 controller for TextLabel Playground demo.
 */
module guidemo.pages.textlabel_controller;

import guidemo.common : PageControllerParams, isKey, syncPageStatus;
import guidemo.demo_model_helpers : isPageActive;
import guidemo.model : DemoModel, DemoPage, TextLabelPageModel;
import guidemo.pages.textlabel_page : TextLabelPage;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.events.keyboard : Keycode, Scancode;
import yguilib.model : ModelTracker;
import yguilib.widgets.drawing_comp : TextLabel;

/// Parameters for constructing TextLabelPageController.
alias TextLabelPageControllerParams =
  PageControllerParams!(TextLabelPage, ModelTracker!TextLabelPageModel);

/// Controller handling Page 2 keyboard shortcuts for TextLabel options.
final class TextLabelPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref TextLabelPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    this.demoTracker = ModelTracker!DemoModel.from(params.getDemoTracker());
    this.page = params.page;
    this.tracker = ModelTracker!TextLabelPageModel.from(params.getTrackers());
    syncPageStatus(
      this.demoTracker,
      DemoPage.textLabel,
      page.formatStatus()
    );
  }

  invariant {
    assert(page !is null);
  }

  override Effects update() {
    const bool demoChanged = demoTracker.update();
    const bool pageChanged = tracker.update();
    const bool statusChanged = syncPageStatus(
      demoTracker,
      DemoPage.textLabel,
      page.formatStatus()
    );
    if (statusChanged) {
      demoTracker.update();
      requestUpdate();
    }
    return (demoChanged || pageChanged || statusChanged)
      ? Effects.withView()
      : Effects();
  }

  override bool updateView() {
    page.update();
    return true;
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() == AppEvent.Kind.keyDown &&
        isPageActive(demoTracker.getModel(), DemoPage.textLabel)) {
      if (handlePageKey(ev)) {
        return HandleResult.consumedUpdate();
      }
    }
    return super.handleEvent(ev);
  }

private:
  bool handlePageKey(in AppEvent ev) {
    auto model = tracker.edit();
    bool handled = true;
    if (isKey(ev, Keycode.m, Scancode.m)) {
      model.labelMultiline = !model.labelMultiline;
    } else if (isKey(ev, Keycode.e, Scancode.e)) {
      model.labelEllipsis = !model.labelEllipsis;
    } else if (isKey(ev, Keycode.l, Scancode.l)) {
      const size_t nextAlign = (cast(size_t) model.labelAlignment + 1) % 3;
      model.labelAlignment = cast(TextLabel.Alignment) nextAlign;
    } else if (isKey(ev, Keycode.t, Scancode.t)) {
      model.labelSampleIndex = (model.labelSampleIndex + 1) %
        TextLabelPage.labelInteractiveSamples.length;
    } else {
      handled = false;
    }
    tracker.commit(model);
    return handled;
  }

  ModelTracker!DemoModel demoTracker;
  ModelTracker!TextLabelPageModel tracker;
  TextLabelPage page;
}

unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.widget : Widget;

  auto ui = makeHeadlessUiSystem();
  auto demoModel = new DemoModel();
  auto demoTracker = ModelTracker!DemoModel(demoModel);
  auto root = new Widget(ui.nextWidgetId());
  auto pageTracker = ModelTracker!TextLabelPageModel(
    new TextLabelPageModel()
  );
  auto page = new TextLabelPage(ui, root, pageTracker);
  TextLabelPageControllerParams params;
  params.withUi(ui)
    .withDemoTracker(demoTracker)
    .withTrackers(pageTracker)
    .withPage(page);
  auto ctrl = new TextLabelPageController(params);

  AppEvent makeKeyDown(Keycode k, Scancode sc) {
    return AppEvent.keyEvent(
      AppEvent.Kind.keyDown,
      AppEvent.KeyData(1, k, sc)
    );
  }

  // When on Page 1 (activePage == 0), Page 2 shortcuts are ignored
  auto hrIgnored = ctrl.handleEvent(makeKeyDown(Keycode.m, Scancode.m));
  assert(hrIgnored == HandleResult.nothing());
  assert(!hrIgnored.consume);
  assert(pageTracker.getModel().labelMultiline);

  // Switch to Page 2 (activePage == DemoPage.textLabel)
  auto dm = demoTracker.edit();
  dm.activePage = DemoPage.textLabel;
  demoTracker.commit(dm);

  assert(ctrl.update() == Effects.withView());
  assert(ctrl.update() == Effects());
  ctrl.updateView();

  auto hrM = ctrl.handleEvent(makeKeyDown(Keycode.m, Scancode.m));
  assert(hrM.effects.update);
  assert(hrM.consume);
  assert(!pageTracker.getModel().labelMultiline);

  auto hrL = ctrl.handleEvent(makeKeyDown(Keycode.l, Scancode.l));
  assert(hrL.consume);
  assert(pageTracker.getModel().labelAlignment == TextLabel.Alignment.center);

  // Unrelated key [D] is not consumed
  auto hrD = ctrl.handleEvent(makeKeyDown(Keycode.d, Scancode.d));
  assert(hrD == HandleResult.nothing());
  assert(!hrD.consume);
}
