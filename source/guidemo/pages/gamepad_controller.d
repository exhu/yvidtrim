/**
 * gamepad_controller.d - Page 11 controller for the Canvas 2D gamepad showcase.
 */
module guidemo.pages.gamepad_controller;

import guidemo.common : PageControllerParams, syncPageStatus;
import guidemo.model : DemoModel, DemoPage, GamepadPageModel;
import guidemo.pages.gamepad_page : GamepadPage;
import yguilib.controller : DefaultController;
import yguilib.model_store : ModelHandle;

/// Parameters for constructing GamepadPageController.
alias GamepadPageControllerParams =
  PageControllerParams!(GamepadPage, ModelHandle!GamepadPageModel);

/// Controller synchronizing Page 11 visibility and status bar text.
final class GamepadPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref GamepadPageControllerParams params) {
    assert(params.ui !is null, "ui must not be null");
    assert(params.page !is null, "page must not be null");
    super(params.ui);
    fDemo = params.getDemo();
    fModel = params.getModels();
    page = params.page;
    auto store = params.ui.getModelStore();
    if (!fDemo.getSlotId().isNull) {
      store.watchController(fDemo.getSlotId(), this);
    }
    if (!fModel.getSlotId().isNull) {
      store.watchController(fModel.getSlotId(), this);
    }
    syncPageStatus(fDemo, DemoPage.gamepad, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override void onModelsChanged() {
    syncPageStatus(fDemo, DemoPage.gamepad, page.formatStatus());
  }

private:
  ModelHandle!DemoModel fDemo;
  ModelHandle!GamepadPageModel fModel;
  GamepadPage page;
}

unittest {
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;
  import yguilib.widgets.widget : Widget;

  auto ui = makeHeadlessUiSystem();
  auto store = ui.getModelStore();
  auto root = new Widget(ui.nextWidgetId());
  auto demoHandle = store.createShared!DemoModel();
  auto pageHandle = store.createShared!GamepadPageModel();
  auto page = new GamepadPage(ui, root, pageHandle.reader());
  GamepadPageControllerParams params;
  params.withUi(ui)
    .withDemo(demoHandle)
    .withModels(pageHandle)
    .withPage(page);
  auto ctrl = new GamepadPageController(params);
  ui.pushController(ctrl);

  assert(demoHandle.get().statusText == "");

  demoHandle.mutate((dm) { dm.activePage = DemoPage.gamepad; });
  runQueuedEvents(ui);
  assert(demoHandle.get().statusText ==
    "Page 11: Gamepad | Path2d SVG & color helpers (600x400)");

  demoHandle.mutate((dm) { dm.activePage = DemoPage.canvas; });
  runQueuedEvents(ui);
}
