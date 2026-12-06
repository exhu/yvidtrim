module yguilib.events.builder;

import yguilib.events : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.widget : Widget;

/// Builder for constructing view `AppEvent` instances with `ViewData` payloads.
struct ViewAppEventBuilder {
  /// Constructs a builder with a registered event id (not null).
  this(EventId id) {
    assert(!id.isNull, "event id must not be null");
    viewData.id = id;
  }

  /// Sets the event id (not null).
  ref ViewAppEventBuilder id(EventId id) return {
    assert(!id.isNull, "event id must not be null");
    viewData.id = id;
    return this;
  }

  /// Sets the originating widget.
  ///
  /// Params:
  ///   w = Originating widget. Allowed to be null.
  ref ViewAppEventBuilder widget(Widget w) return {
    viewData.widget = w;
    return this;
  }

  /// Sets the nearest view widget ancestor.
  ///
  /// Params:
  ///   vw = Nearest view widget ancestor. Allowed to be null.
  ref ViewAppEventBuilder viewWidget(Widget vw) return {
    viewData.viewWidget = vw;
    return this;
  }

  /// Sets the typed inline payload.
  ref ViewAppEventBuilder payload(T)(T val) return {
    viewData.payload.set!T(val);
    return this;
  }

  /// Builds and returns the configured AppEvent.
  AppEvent build() {
    return AppEvent.viewEvent(viewData);
  }

private:
  AppEvent.ViewData viewData;
}

unittest {
  import yguilib.render.render_types : RectF;

  auto parent = new Widget(1);
  parent.rect = RectF(0, 0, 100, 100);
  auto child = new Widget(2);
  child.rect = RectF(10, 10, 50, 50);
  parent.addChild(child);

  // Test 1: Full fluent configuration starting from empty builder
  struct SampleVal {
    ulong v;
  }

  auto ev1 = ViewAppEventBuilder()
    .id(EventId(1))
    .widget(child)
    .viewWidget(parent)
    .payload(SampleVal(42))
    .build();

  assert(ev1.kind == AppEvent.Kind.view);
  assert(ev1.view.id == EventId(1));
  assert(ev1.view.widget is child);
  assert(ev1.view.viewWidget is parent);
  assert(ev1.view.payload.get!SampleVal().v == 42);

  // Test 2: Parameterized constructor (id only)
  auto ev2 = ViewAppEventBuilder(EventId(2))
    .widget(child)
    .payload(SampleVal(1))
    .build();

  assert(ev2.kind == AppEvent.Kind.view);
  assert(ev2.view.id == EventId(2));
  assert(ev2.view.widget is child);
  assert(ev2.view.viewWidget is null);
  assert(ev2.view.payload.get!SampleVal().v == 1);

  // Test 3: Parameterized constructor with chained widget
  auto ev3 = ViewAppEventBuilder(EventId(3)).widget(child).build();
  assert(ev3.kind == AppEvent.Kind.view);
  assert(ev3.view.id == EventId(3));
  assert(ev3.view.widget is child);
  assert(ev3.view.viewWidget is null);
  assert(ev3.view.payload.empty());

  // Test 4: Class reference inside a struct payload
  static class TestPayload {
    int id;
    this(int id) {
      this.id = id;
    }
  }
  struct ClassRefPayload {
    TestPayload obj;
  }

  auto ev4 = ViewAppEventBuilder(EventId(4))
    .payload(ClassRefPayload(new TestPayload(777)))
    .build();

  assert(ev4.view.payload.get!ClassRefPayload().obj !is null);
  assert(ev4.view.payload.get!ClassRefPayload().obj.id == 777);
}
