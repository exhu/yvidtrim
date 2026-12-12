/**
 * gamepad_controller.d - Page 11 controller for the Canvas 2D gamepad showcase.
 */
module guidemo.pages.gamepad_controller;

import guidemo.common : PageControllerParams, syncPageStatus;
import guidemo.model : DemoModel, DemoPage, GamepadPageModel;
import guidemo.pages.gamepad_page : GamepadPage;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.model : ModelTracker;

/// Parameters for constructing GamepadPageController.
alias GamepadPageControllerParams =
  PageControllerParams!(GamepadPage, ModelTracker!GamepadPageModel);

/// Controller synchronizing Page 11 visibility and status bar text.
final class GamepadPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref GamepadPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    this.demoTracker = ModelTracker!DemoModel.from(params.getDemoTracker());
    this.tracker = ModelTracker!GamepadPageModel.from(params.getTrackers());
    this.page = params.page;
    syncPageStatus(
      this.demoTracker,
      DemoPage.gamepad,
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
      DemoPage.gamepad,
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

private:
  ModelTracker!DemoModel demoTracker;
  ModelTracker!GamepadPageModel tracker;
  GamepadPage page;
}

unittest {
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.widget : Widget;

  auto ui = makeHeadlessUiSystem();
  auto root = new Widget(ui.nextWidgetId());
  auto demoTracker = ModelTracker!DemoModel(new DemoModel());
  auto pageTracker = ModelTracker!GamepadPageModel(new GamepadPageModel());
  auto page = new GamepadPage(ui, root, pageTracker);
  GamepadPageControllerParams params;
  params.withUi(ui)
    .withDemoTracker(demoTracker)
    .withTrackers(pageTracker)
    .withPage(page);
  auto ctrl = new GamepadPageController(params);

  assert(demoTracker.getModel().statusText == "");

  auto dm = demoTracker.edit();
  dm.activePage = DemoPage.gamepad;
  demoTracker.commit(dm);
  assert(ctrl.update() == Effects.withView());
  assert(demoTracker.getModel().statusText ==
    "Page 11: Gamepad | Path2d SVG & color helpers (600x400)");
  ctrl.updateView();

  dm = demoTracker.edit();
  dm.activePage = DemoPage.canvas;
  demoTracker.commit(dm);
  assert(ctrl.update() == Effects.withView());
  ctrl.updateView();
}
