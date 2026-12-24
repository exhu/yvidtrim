/**
 * view_args.d - Checks the `ViewArguments` of a composite widget against the
 * events and models its `ViewComponent` declares.
 */
module yguilib.widgets.internal.view_args;

import std.algorithm.searching : canFind;
import yguilib.events.event_id : EventRegistry;
import yguilib.model_registry : ModelRegistry;
import yguilib.widgets.widget : ViewArguments, ViewComponent, Widget;

package(yguilib):

/**
 * Asserts that the arguments of `w` match its declaration; a no-op when `w`
 * has neither.
 *
 * - Declared and user events must be registered in `events`. Only declared
 *   events may be mapped; an event may be left unmapped (it is then sent
 *   under its declared id) or mapped to the null id (not sent).
 * - Every declared model must be passed, with a matching type; other models
 *   must not be.
 */
void checkViewArguments(Widget w, EventRegistry events, ModelRegistry models) {
  assert(w !is null, "w must not be null");
  assert(events !is null, "events must not be null");
  assert(models !is null, "models must not be null");
  const ViewComponent view = w.components.view;
  const ViewArguments args = w.components.viewArgs;
  assert(
    args is null || view !is null,
    "ViewArguments need a ViewComponent: " ~ w.name
  );
  if (view is null) {
    return;
  }
  checkEvents(w.name, view, args, events);
  checkModels(w.name, view, args, models);
}

private:

/// `args` may be null.
void checkEvents(
  string widgetName,
  const ViewComponent view,
  const ViewArguments args,
  EventRegistry events
) {
  foreach (id; view.declaredEvents) {
    assert(
      events.isRegistered(id),
      widgetName ~ ": declared event is not registered: " ~ events.name(id)
    );
  }
  if (args is null) {
    return;
  }
  foreach (ref const p; args.events.entries()) {
    assert(
      view.declaredEvents.canFind(p.from),
      widgetName ~ ": event is not declared: " ~ events.name(p.from)
    );
    assert(
      p.to.isNull || events.isRegistered(p.to),
      widgetName ~ ": user event is not registered: " ~ events.name(p.to)
    );
  }
}

/// `args` may be null.
void checkModels(
  string widgetName,
  const ViewComponent view,
  const ViewArguments args,
  ModelRegistry models
) {
  foreach (param, id; view.declaredModels) {
    assert(
      models.isRegistered(id),
      widgetName ~ ": type of declared model is not registered: " ~ param
    );
    const model = args is null ? null : param in args.models;
    assert(
      model !is null && *model !is null,
      widgetName ~ ": missing model argument: " ~ param
    );
    assert(
      models.isInstance(*model, id),
      widgetName ~ ": model argument '" ~ param ~ "' is not a " ~
        models.name(id)
    );
  }
  if (args is null) {
    return;
  }
  foreach (param, _; args.models) {
    assert(
      param in view.declaredModels,
      widgetName ~ ": model argument is not declared: " ~ param
    );
  }
}

version (unittest) {
  import yguilib.model : VersionedModel;

  final class ArgTestModel : VersionedModel {
  }

  final class WrongTestModel : VersionedModel {
  }

  /// A widget declaring event `toggled` and model parameter `model`.
  final class ArgsFixture {
    import yguilib.events.event_id : EventId;
    import yguilib.model_registry : ModelId;

    EventRegistry events;
    ModelRegistry models;
    EventId toggled;
    EventId userToggled;
    Widget w;

    this() {
      events = new EventRegistry();
      models = new ModelRegistry();
      toggled = events.register("test.toggled");
      userToggled = events.register("test.userToggled");
      const ModelId modelId = models.register!ArgTestModel("test.model");
      w = new Widget(1);
      w.name = "composite";
      w.components.view = new ViewComponent();
      w.components.view.declaredEvents = [toggled];
      w.components.view.declaredModels["model"] = modelId;
      w.components.viewArgs = new ViewArguments();
      w.components.viewArgs.events.set(toggled, userToggled);
      w.components.viewArgs.models["model"] = new ArgTestModel();
    }

    /// Returns the assert message of the check, or null when it passes.
    string failure() {
      import core.exception : AssertError;

      try {
        checkViewArguments(w, events, models);
      } catch (AssertError e) {
        return e.msg;
      }
      return null;
    }
  }
}

// Accepted arguments.
unittest {
  import yguilib.events.event_id : nullEventId;

  auto f = new ArgsFixture();
  assert(f.failure() is null);
  // Suppressed and unmapped events.
  f.w.components.viewArgs.events.set(f.toggled, nullEventId);
  assert(f.failure() is null);
  f.w.components.viewArgs.events.clear();
  assert(f.failure() is null);
  // Widgets without a declaration or arguments.
  checkViewArguments(new Widget(2), f.events, f.models);
  f.w.components.viewArgs = null;
  f.w.components.view = new ViewComponent();
  assert(f.failure() is null);
}

// Rejected events.
unittest {
  import yguilib.events.event_id : EventId;

  auto f = new ArgsFixture();
  f.w.components.viewArgs.events.set(f.userToggled, f.toggled);
  assert(f.failure() ==
    "composite: event is not declared: test.userToggled");

  f = new ArgsFixture();
  f.w.components.viewArgs.events.set(f.toggled, EventId(999));
  assert(f.failure() == "composite: user event is not registered: #999");

  f = new ArgsFixture();
  f.w.components.view.declaredEvents ~= EventId(999);
  assert(f.failure() == "composite: declared event is not registered: #999");
}

// Rejected models and a missing ViewComponent.
unittest {
  import yguilib.model_registry : ModelId;

  auto f = new ArgsFixture();
  f.w.components.viewArgs.models["model"] = new WrongTestModel();
  assert(f.failure() ==
    "composite: model argument 'model' is not a test.model");
  f.w.components.viewArgs.models["model"] = null;
  assert(f.failure() == "composite: missing model argument: model");
  f.w.components.viewArgs = null;
  assert(f.failure() == "composite: missing model argument: model");

  f = new ArgsFixture();
  f.w.components.viewArgs.models["extra"] = new ArgTestModel();
  assert(f.failure() == "composite: model argument is not declared: extra");

  f = new ArgsFixture();
  f.w.components.view.declaredModels["model"] = ModelId(999);
  assert(f.failure() ==
    "composite: type of declared model is not registered: model");

  f = new ArgsFixture();
  f.w.components.view = null;
  assert(f.failure() == "ViewArguments need a ViewComponent: composite");
}
