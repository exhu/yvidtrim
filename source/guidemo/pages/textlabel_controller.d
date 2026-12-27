/**
 * textlabel_controller.d - Page 2 controller for TextLabel Playground demo.
 */
module guidemo.pages.textlabel_controller;

import guidemo.common : PageModelParams, isKey, syncPageStatusHandle;
import guidemo.demo_model_helpers : isPageActive;
import guidemo.model : DemoModel, DemoPage, TextLabelPageModel;
import guidemo.pages.textlabel_page : TextLabelPage;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.events.keyboard : Keycode, Scancode;
import yguilib.model_store : ModelHandle;
import yguilib.widgets.drawing_comp : TextLabel;

/// Parameters for constructing TextLabelPageController.
alias TextLabelPageControllerParams =
  PageModelParams!(TextLabelPage, ModelHandle!TextLabelPageModel);

/// Controller handling Page 2 keyboard shortcuts for TextLabel options.
final class TextLabelPageController : DefaultController {
  @disable this();

  /// Constructs the controller from fluent `params`.
  this(ref TextLabelPageControllerParams params) {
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
    syncPageStatusHandle(fDemo, DemoPage.textLabel, page.formatStatus());
  }

  invariant {
    assert(page !is null);
  }

  override void onModelsChanged() {
    syncPageStatusHandle(fDemo, DemoPage.textLabel, page.formatStatus());
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() == AppEvent.Kind.keyDown &&
        isPageActive(fDemo.get(), DemoPage.textLabel)) {
      if (handlePageKey(ev)) {
        return HandleResult.consumed();
      }
    }
    return super.handleEvent(ev);
  }

private:
  bool handlePageKey(in AppEvent ev) {
    auto model = fModel.edit();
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
    fModel.commit(model);
    return handled;
  }

  ModelHandle!DemoModel fDemo;
  ModelHandle!TextLabelPageModel fModel;
  TextLabelPage page;
}

unittest {
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;
  import yguilib.widgets.widget : Widget;

  auto ui = makeHeadlessUiSystem();
  auto store = ui.getModelStore();
  auto demoHandle = store.createShared!DemoModel();
  auto root = new Widget(ui.nextWidgetId());
  auto pageHandle = store.createShared!TextLabelPageModel();
  auto page = new TextLabelPage(ui, root, pageHandle.reader());
  TextLabelPageControllerParams params;
  params.withUi(ui)
    .withDemo(demoHandle)
    .withModels(pageHandle)
    .withPage(page);
  auto ctrl = new TextLabelPageController(params);
  ui.pushController(ctrl);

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
  assert(pageHandle.get().labelMultiline);

  // Switch to Page 2 (activePage == DemoPage.textLabel)
  demoHandle.mutate((dm) { dm.activePage = DemoPage.textLabel; });
  runQueuedEvents(ui);
  assert(demoHandle.get().statusText.length > 0);

  auto hrM = ctrl.handleEvent(makeKeyDown(Keycode.m, Scancode.m));
  assert(hrM.consume);
  assert(!pageHandle.get().labelMultiline);

  auto hrL = ctrl.handleEvent(makeKeyDown(Keycode.l, Scancode.l));
  assert(hrL.consume);
  assert(pageHandle.get().labelAlignment == TextLabel.Alignment.center);
  runQueuedEvents(ui);

  // Unrelated key [D] is not consumed
  auto hrD = ctrl.handleEvent(makeKeyDown(Keycode.d, Scancode.d));
  assert(hrD == HandleResult.nothing());
  assert(!hrD.consume);
}
