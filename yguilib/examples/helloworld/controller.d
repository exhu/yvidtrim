module helloworld.controller;

import helloworld.model : HelloModel, helloTextPalette;
import helloworld.view : HelloEvents, HelloView;
import yguilib.controller : DefaultController, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.model_store : ModelHandle;
import yguilib.uisystem : UiSystem;

/// Controller cycling the Hello World text color when the button is pressed.
final class HelloController : DefaultController {
public:
  @disable this();

  this(
    UiSystem ui,
    ModelHandle!HelloModel handle,
    HelloView view
  ) {
    assert(ui !is null, "UiSystem must not be null");
    assert(view !is null, "HelloView must not be null");
    super(ui);
    this.view = view;
    fHandle = handle;
  }

  invariant {
    assert(view !is null);
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() == AppEvent.Kind.view &&
        ev.getView().id == view.events.cycleColor) {
      fHandle.mutate((m) {
        m.colorIndex = (m.colorIndex + 1) % helloTextPalette.length;
      });
      return HandleResult.consumed();
    }
    return super.handleEvent(ev);
  }

private:
  HelloView view;
  ModelHandle!HelloModel fHandle;
}

unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem, runQueuedEvents;

  auto ui = makeHeadlessUiSystem();
  auto handle = ui.getModelStore().createShared!HelloModel();
  auto view = new HelloView(ui, handle.reader());
  auto ctrl = new HelloController(ui, handle, view);

  auto label = view.contentWidget().getChildren()[0];
  assert(label.components.textLabel.color == helloTextPalette[0]);

  foreach (i; 1 .. helloTextPalette.length + 1) {
    auto ev = ViewAppEventBuilder(ui.getEvents().set!HelloEvents().cycleColor)
      .build();
    auto hr = ctrl.handleEvent(ev);
    assert(hr.consume);
    runQueuedEvents(ui);
    assert(
      label.components.textLabel.color ==
        helloTextPalette[i % helloTextPalette.length]
    );
  }

  const auto closeEv = AppEvent.makeNoRepeat(AppEvent.Kind.windowClose);
  const auto closeHr = ctrl.handleEvent(closeEv);
  // Not consumed: the dispatcher's default quits.
  assert(!closeHr.consume);
}
