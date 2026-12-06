module yguilib.controls.control_events;

import yguilib.events.event_id : EventRegistry;

/**
 * Registers the event sets of yguilib control modules that have no widget
 * system of their own (`EventRegistry.registerSet`, prefix
 * `"yguilib.<group>"`). Called once by `UiSystemImpl`'s constructor right
 * after the widget systems are registered (those register their own sets
 * in their constructors). Main-thread only.
 */
void registerControlEvents(EventRegistry registry) {
  assert(registry !is null);
}

unittest {
  auto registry = new EventRegistry();
  registerControlEvents(registry);
  assert(registry.length == 0);
}
