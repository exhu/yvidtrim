module yguilib.events.builder;

import yguilib.events : AppEvent;
import yguilib.events.event_id : EventId;
import yguilib.widget : Widget;

/// Builder for constructing view `AppEvent` instances with `ViewData` payloads.
struct ViewAppEventBuilder {
  /// Constructs a builder with a pre-configured event name.
  this(string eventName) {
    viewData.eventName = eventName;
  }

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

  /// Sets the event name.
  ref ViewAppEventBuilder eventName(string name) return {
    viewData.eventName = name;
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

  /// Sets the primary value in the opaque payload array and zeroes the rest.
  ref ViewAppEventBuilder value(ulong val) return {
    viewData.value = 0;
    viewData.value[0] = val;
    return this;
  }

  /// Sets the full opaque payload array.
  ref ViewAppEventBuilder valueArray(
    in ulong[AppEvent.ViewData.valueSize] val
  ) return {
    viewData.value = val;
    return this;
  }

  /// Sets the custom user payload object.
  ///
  /// Params:
  ///   obj = Custom payload object. Allowed to be null.
  ref ViewAppEventBuilder data(Object obj) return {
    viewData.data = obj;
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
  auto ev1 = ViewAppEventBuilder()
    .eventName("buttonClick")
    .widget(child)
    .viewWidget(parent)
    .value(42)
    .build();

  assert(ev1.kind == AppEvent.Kind.view);
  assert(ev1.view.eventName == "buttonClick");
  assert(ev1.view.widget is child);
  assert(ev1.view.viewWidget is parent);
  assert(ev1.view.value[0] == 42);
  assert(ev1.view.data is null);

  // Test 2: Parameterized constructor (eventName only)
  auto ev2 = ViewAppEventBuilder("menuAction")
    .widget(child)
    .value(1)
    .build();

  assert(ev2.kind == AppEvent.Kind.view);
  assert(ev2.view.eventName == "menuAction");
  assert(ev2.view.widget is child);
  assert(ev2.view.viewWidget is null);
  assert(ev2.view.value[0] == 1);

  // Test 3: Parameterized constructor with chained widget
  auto ev3 = ViewAppEventBuilder("itemSelected").widget(child).build();
  assert(ev3.kind == AppEvent.Kind.view);
  assert(ev3.view.eventName == "itemSelected");
  assert(ev3.view.widget is child);
  assert(ev3.view.viewWidget is null);
  assert(ev3.view.value[0] == 0);

  // Test 4: Custom object payload
  static class TestPayload {
    int id;
    this(int id) {
      this.id = id;
    }
  }

  auto ev4 = ViewAppEventBuilder("withPayload")
    .data(new TestPayload(777))
    .value(99)
    .build();

  assert(ev4.view.data !is null);
  assert((cast(TestPayload)ev4.view.data).id == 777);
  assert(ev4.view.value[0] == 99);

  // Test 5: Setting full value array
  ulong[AppEvent.ViewData.valueSize] fullVal = [10, 20, 30, 40];
  auto ev6 = ViewAppEventBuilder("fullVal")
    .valueArray(fullVal)
    .build();
  assert(ev6.view.value == fullVal);

  // Test 6: Event id
  auto ev7 = ViewAppEventBuilder(EventId(5)).widget(child).build();
  assert(ev7.view.id == EventId(5));
  assert(ev7.view.eventName.length == 0);
  auto ev8 = ViewAppEventBuilder("named").id(EventId(6)).build();
  assert(ev8.view.id == EventId(6));
  assert(ev8.view.eventName == "named");
}
