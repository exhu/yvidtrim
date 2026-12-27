module yguilib.model;

import yguilib.model_store : ModelSlotId, ModelStore, nullModelSlotId;

alias ModelVersion = size_t;


/// helps with versioning changes. Put code which updates fields between calls
/// to edit() and commit().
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

struct ModelTracker(T : VersionedModel) {
  @disable this();

  this(T m) {
    assert(m !is null);
    this.m = m;
  }

  invariant {
    assert(m !is null);
  }

  static ModelTracker!T from(ref ModelTracker!T other) {
    return ModelTracker!T(other.m);
  }

  const(T) getModel() const {
    return m;
  }

  /// Returns the tracked model to hand it on (e.g. as a view argument);
  /// change it only between `edit()` and `commit()`.
  T getSharedModel() {
    return m;
  }

  T edit() {
    m.edit();
    return m;
  }

  void commit(ref T pm) {
    assert(pm is m);
    m.commit();
    pm = null;
  }

  /// true if new version
  bool update() {
    bool changed = getModel().getModelVersion() != lastSeenVersion;
    if (changed)
      lastSeenVersion = getModel().getModelVersion();

    return changed;
  }

private:
  T m;
  ModelVersion lastSeenVersion;
}

unittest {
  static class MyModel : VersionedModel {
    int value;
  }
  auto m = new MyModel;
  auto t = ModelTracker!MyModel(m);
  assert(t.update());
  assert(!t.update());
  m.edit();
  m.commit();
  assert(t.update());
  assert(!t.update());
  assert(m.fModelVersion == 2);
  assert(t.lastSeenVersion == 2);

  // Test from, edit, and commit on tracker
  auto t2 = ModelTracker!MyModel.from(t);
  assert(t2.getModel() is m);
  assert(t2.getSharedModel() is m);
  assert(t2.update());
  assert(!t2.update());
  auto editable = t2.edit();
  editable.value = 42;
  t2.commit(editable);
  assert(editable is null);
  assert(t2.getModel().value == 42);
  assert(m.fModelVersion == 3);
  assert(t2.update());
  assert(t.update());
}
