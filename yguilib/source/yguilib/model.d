module yguilib.model;

import yguilib.model_store : ModelSlotId, ModelStore, nullModelSlotId;

alias ModelVersion = size_t;


/// helps with versioning changes. Put code which updates fields between calls
/// to edit() and commit(). Register models in a `ModelStore` and access them
/// through `ModelHandle!T` (read/write) or `ModelReader!T` (read-only).
///
/// A shared model (read by a controller or by another view) is changed in event
/// handlers, `Controller.update()` and timers, never in
/// `Controller.updateView()`: readers that have already run would keep showing
/// the old values. The writer requests `Effects.update` if other controllers
/// may depend on the change, or only `Effects.view` if just its view shows it.
/// A view may change a model in its `update()` only while the model is private
/// to it (display state that nothing else reads).
///
/// One-time requests (e.g. "scroll to X") are numbered by the model; each view
/// remembers the last number it applied instead of clearing the request.
abstract class VersionedModel {
  ModelVersion getModelVersion() const {
    return fModelVersion;
  }

  /// Returns the store slot id, or `nullModelSlotId` when unregistered.
  ModelSlotId getSlotId() const nothrow @safe @nogc {
    return fSlot;
  }

  /// Returns true when this model is registered in a `ModelStore`.
  bool isRegisteredInStore() const nothrow @safe @nogc {
    return fStore !is null && !fSlot.isNull;
  }

  /// mark dirty
  void edit() {
    assert(!editStarted, "contains previously undeclared changes");
    editStarted = true;
  }

  /// finish editing, increment version
  void commit() {
    assert(editStarted, "changes not previously declared");
    fModelVersion += 1;
    editStarted = false;
    if (fStore !is null) {
      fStore.markDirty(fSlot.index);
    }
  }

package(yguilib):
  ModelStore fStore; // allowed to be null when unregistered/standalone
  ModelSlotId fSlot = nullModelSlotId;

private:
  ModelVersion fModelVersion = 1;
  bool editStarted;
}

unittest {
  static class MyModel : VersionedModel {}
  auto m = new MyModel;
  m.edit();
  m.commit();
  assert(m.fModelVersion == 2);
}
