module helloworld.controller;

import helloworld.model : HelloModel, helloTextPalette;
import helloworld.view : HelloEvents, HelloView;
import yguilib.controller : DefaultController, Effects, HandleResult;
import yguilib.events.app_event : AppEvent;
import yguilib.model : ModelTracker;
import yguilib.uisystem : UiSystem;

/// Controller cycling the Hello World text color when the button is pressed.
final class HelloController : DefaultController {
public:
  @disable this();

  this(
    UiSystem ui,
    ref ModelTracker!HelloModel otherTracker,
    HelloView view
  ) {
    assert(ui !is null, "UiSystem must not be null");
    assert(view !is null, "HelloView must not be null");
    super(ui);
    this.view = view;
    tracker = ModelTracker!HelloModel.from(otherTracker);
  }

  invariant {
    assert(view !is null);
  }

  override Effects update() {
    return tracker.update() ? Effects.withView() : Effects();
  }

  override bool updateView() {
    view.update();
    return true;
  }

  override HandleResult handleEvent(AppEvent ev) {
    if (ev.getKind() == AppEvent.Kind.view &&
        ev.getView().id == view.events.cycleColor) {
      auto m = tracker.edit();
      m.colorIndex = (m.colorIndex + 1) % helloTextPalette.length;
      tracker.commit(m);
      return HandleResult.consumedUpdate();
    }
    return super.handleEvent(ev);
  }

private:
  HelloView view;
  ModelTracker!HelloModel tracker;
}

unittest {
  import yguilib.events.app_event : ViewAppEventBuilder;
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  auto tracker = ModelTracker!HelloModel(new HelloModel());
  auto view = new HelloView(ui, tracker);
  auto ctrl = new HelloController(ui, tracker, view);

  view.update();
  auto label = view.contentWidget().getChildren()[0];
  assert(label.components.textLabel.color == helloTextPalette[0]);

  foreach (i; 1 .. helloTextPalette.length + 1) {
    auto ev = ViewAppEventBuilder(ui.getEvents().set!HelloEvents().cycleColor)
      .build();
    auto hr = ctrl.handleEvent(ev);
    assert(hr.effects.update);
    assert(hr.consume);
    assert(ctrl.update() == Effects.withView());
    assert(ctrl.updateView());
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
