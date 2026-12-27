/// Generational model storage, ownership scopes, compile-time read/write
/// handles, and zero-GC dirty/observer tracking for `VersionedModel`.
module yguilib.model_store;

import std.typecons : rebindable, Rebindable;
import yguilib.controller : Controller;
import yguilib.internal.allochelpers : ReusableArray, SmallBuffer;
import yguilib.internal.serhelpers : SerIgnore;
import yguilib.model : ModelVersion, VersionedModel;
import yguilib.widgets.system : WidgetSystem;
import yguilib.widgets.widget : Widget;

/// Generational identifier for a slot inside a `ModelStore`.
/// Index `0` and generation `0` are reserved for `nullModelSlotId`.
struct ModelSlotId {
  uint index;
  uint generation;

  /// Returns true when this id represents no slot.
  bool isNull() const nothrow @safe @nogc pure {
    return index == 0;
  }
}

/// Sentinel representing an unregistered or invalid model slot.
enum ModelSlotId nullModelSlotId = ModelSlotId(0, 0);

/// Ownership scope controlling a registered model's lifetime.
enum ModelOwnerKind {
  system,
  app,
  controller,
  widget,
}

/// Callback invoked when a watched model changes and a view must update.
alias ViewUpdateCallback = void delegate();

/// Subscription entry pairing a view callback with its owning object.
/// `owner` is allowed to be null for `system`-owned view callbacks.
struct ViewWatch {
  Object owner;
  ViewUpdateCallback callback;

  /// Compares both owner identity and callback target/function pointer.
  bool opEquals(in ViewWatch rhs) const nothrow @safe @nogc {
    return owner is rhs.owner && callback == rhs.callback;
  }
}

/// Read/write handle to a `VersionedModel`, optionally backed by a
/// `ModelStore` slot with generational liveness checks.
struct ModelHandle(T : VersionedModel) {
  @disable this();

  /// Wraps `model`, picking up its store/slot link if registered.
  this(T model) {
    assert(model !is null, "model must not be null");
    fModel = model;
    VersionedModel base = model;
    fStore = base.fStore;
    fSlot = base.fSlot;
  }

  invariant {
    assert(fModel !is null);
  }

  /// Returns true if unregistered (standalone) or its store slot is alive.
  bool isAlive() const nothrow @safe @nogc {
    return fStore is null ? true : fStore.isAlive(fSlot);
  }

  /// Returns the backing slot id, or `nullModelSlotId` if standalone.
  ModelSlotId getSlotId() const nothrow @safe @nogc {
    return fSlot;
  }

  /// Returns a read-only view of the underlying model.
  const(T) get() const {
    assertAlive();
    return fModel;
  }

  /// Begins an edit transaction on the model and returns a mutable reference.
  T edit() {
    assertAlive();
    fModel.edit();
    return fModel;
  }

  /// Commits a transaction started by `edit()` and clears `m`.
  void commit(ref T m) {
    assertAlive();
    assert(m is fModel, "commit model mismatch");
    fModel.commit();
    m = null;
  }

  /// Runs `fn` inside an `edit()`/`commit()` pair.
  void mutate(scope void delegate(T) fn) {
    assert(fn !is null, "fn must not be null");
    T m = edit();
    fn(m);
    commit(m);
  }

  /// Creates a read-only handle referencing the same model.
  ModelReader!T reader() const {
    assertAlive();
    return ModelReader!T(fModel);
  }

package(yguilib):
  /// Returns the underlying mutable model for internal composite helpers.
  T rawModel() {
    assertAlive();
    return fModel;
  }

private:
  void assertAlive() const {
    assert(isAlive(), "ModelHandle used after model was disposed");
  }

  T fModel;
  @SerIgnore ModelStore fStore;
  ModelSlotId fSlot = nullModelSlotId;
}

/// Compile-time read-only handle to a `VersionedModel` with per-reader
/// version tracking. Exposes no mutating API.
struct ModelReader(T : VersionedModel) {
  @disable this();

  /// Wraps `model`, picking up its store/slot link if registered.
  this(const T model) {
    assert(model !is null, "model must not be null");
    fModel = rebindable(model);
    const VersionedModel base = model;
    fStore = rebindable(base.fStore);
    fSlot = base.fSlot;
  }

  invariant {
    assert(fModel.get !is null);
  }

  /// Returns true if unregistered (standalone) or its store slot is alive.
  bool isAlive() const nothrow @safe @nogc {
    return fStore.get is null ? true : fStore.get.isAlive(fSlot);
  }

  /// Returns the backing slot id, or `nullModelSlotId` if standalone.
  ModelSlotId getSlotId() const nothrow @safe @nogc {
    return fSlot;
  }

  /// Returns a read-only reference to the underlying model.
  const(T) get() const {
    assertAlive();
    return fModel.get;
  }

  /// Returns true if the model version changed since the previous call.
  bool changed() {
    assertAlive();
    const ModelVersion ver = fModel.get.getModelVersion();
    if (ver != fLastSeen) {
      fLastSeen = ver;
      return true;
    }
    return false;
  }

private:
  void assertAlive() const {
    assert(isAlive(), "ModelReader used after model was disposed");
  }

  Rebindable!(const T) fModel;
  @SerIgnore Rebindable!(const ModelStore) fStore;
  ModelSlotId fSlot = nullModelSlotId;
  ModelVersion fLastSeen = 0;
}

/// Central store managing generational `VersionedModel` slots, ownership
/// lifetimes, dirty tracking, and observer subscriptions.
final class ModelStore {
  /// Initializes the store with slot `0` reserved as the null sentinel.
  this() {
    auto sentinel = new ModelSlot();
    sentinel.generation = 0;
    sentinel.alive = false;
    fSlots.push(sentinel);
  }

  /// Registers a unique system-owned model type.
  ModelHandle!T registerSystem(T : VersionedModel)(T model) {
    debug assertMainThread();
    assert(model !is null, "model must not be null");
    assert(!model.isRegisteredInStore(), "model already registered");
    assert(
      findSystemSlot!T().isNull,
      "duplicate system model type registered"
    );
    return registerImpl!T(model, ModelOwnerKind.system, null);
  }

  /// Registers an app-owned shared model.
  ModelHandle!T registerShared(T : VersionedModel)(T model) {
    debug assertMainThread();
    assert(model !is null, "model must not be null");
    assert(!model.isRegisteredInStore(), "model already registered");
    return registerImpl!T(model, ModelOwnerKind.app, null);
  }

  /// Registers a model owned by `owner` controller.
  ModelHandle!T registerForController(T : VersionedModel)(
    Controller owner,
    T model
  ) {
    debug assertMainThread();
    assert(owner !is null, "owner controller must not be null");
    assert(model !is null, "model must not be null");
    assert(!model.isRegisteredInStore(), "model already registered");
    return registerImpl!T(
      model, ModelOwnerKind.controller, cast(Object) owner
    );
  }

  /// Registers a model owned by `owner` widget.
  ModelHandle!T registerForWidget(T : VersionedModel)(
    Widget owner,
    T model
  ) {
    debug assertMainThread();
    assert(owner !is null, "owner widget must not be null");
    assert(model !is null, "model must not be null");
    assert(!model.isRegisteredInStore(), "model already registered");
    return registerImpl!T(model, ModelOwnerKind.widget, owner);
  }

  /// Registers `model` owned by `owner` if not already registered in a store;
  /// otherwise returns a handle to its existing slot (keeping its owner
  /// scope).
  ModelHandle!T ensureRegisteredForWidget(T : VersionedModel)(
    Widget owner,
    T model
  ) {
    assert(owner !is null, "owner widget must not be null");
    assert(model !is null, "model must not be null");
    if (model.isRegisteredInStore()) {
      return ModelHandle!T(model);
    }
    return registerForWidget!T(owner, model);
  }

  /// Allocates and registers a default-constructible system-owned model.
  ModelHandle!T createSystem(T : VersionedModel)()
  if (is(typeof(new T()))) {
    return registerSystem!T(new T());
  }

  /// Allocates and registers a default-constructible app-owned model.
  ModelHandle!T createShared(T : VersionedModel)()
  if (is(typeof(new T()))) {
    return registerShared!T(new T());
  }

  /// Allocates and registers a default-constructible controller-owned model.
  ModelHandle!T createForController(T : VersionedModel)(Controller owner)
  if (is(typeof(new T()))) {
    return registerForController!T(owner, new T());
  }

  /// Allocates and registers a default-constructible widget-owned model.
  ModelHandle!T createForWidget(T : VersionedModel)(Widget owner)
  if (is(typeof(new T()))) {
    return registerForWidget!T(owner, new T());
  }

  /// Returns true when `id` refers to a currently live slot.
  bool isAlive(ModelSlotId id) const nothrow @safe @nogc {
    if (id.isNull || id.index >= fSlots.length) {
      return false;
    }
    const ModelSlot slot = fSlots[id.index];
    return slot.alive && slot.generation == id.generation;
  }

  /// Returns the owner kind for live slot `id`.
  ModelOwnerKind getOwnerKind(ModelSlotId id) const {
    assert(isAlive(id), "model slot is not alive");
    return fSlots[id.index].ownerKind;
  }

  /// Finds the live system slot holding exact type `T`, or
  /// `nullModelSlotId` if none is registered.
  ModelSlotId findSystemSlot(T : VersionedModel)() const {
    foreach (i; 1 .. fSlots.length) {
      const ModelSlot slot = fSlots[i];
      if (
        slot.alive &&
        slot.ownerKind == ModelOwnerKind.system &&
        typeid(slot.model) is typeid(T)
      ) {
        return ModelSlotId(cast(uint) i, slot.generation);
      }
    }
    return nullModelSlotId;
  }

  /// Returns the number of currently live slots.
  size_t getLiveCount() const nothrow @safe @nogc {
    return fLiveCount;
  }

  /// Disposes `id` if alive, clearing its back-link and recycling its index.
  /// Returns true if a live slot was disposed.
  bool dispose(ModelSlotId id) {
    debug assertMainThread();
    if (!isAlive(id)) {
      return false;
    }
    ModelSlot slot = fSlots[id.index];
    if (slot.model !is null) {
      slot.model.fStore = null;
      slot.model.fSlot = nullModelSlotId;
    }
    slot.model = null;
    slot.ownerObj = null;
    slot.dirty = false;
    slot.controllers.clear();
    slot.views.clear();
    slot.systems.clear();
    fDirtySlots.removeFirst(id.index);
    slot.generation++;
    if (slot.generation == 0) {
      slot.generation = 1;
    }
    slot.alive = false;
    fLiveCount--;
    fFreeSlots.push(id.index);
    return true;
  }

  /// Disposes all currently live slots.
  void disposeAll() {
    debug assertMainThread();
    foreach (i; 1 .. fSlots.length) {
      const ModelSlot slot = fSlots[i];
      if (slot.alive) {
        dispose(ModelSlotId(cast(uint) i, slot.generation));
      }
    }
  }

  /// Subscribes `ctrl` to dirty notifications for `slot`.
  void watchController(ModelSlotId slot, Controller ctrl) {
    debug assertMainThread();
    assert(ctrl !is null, "controller must not be null");
    assert(isAlive(slot), "model slot is not alive");
    fSlots[slot.index].controllers.addUnique(ctrl);
  }

  /// Unsubscribes `ctrl` from dirty notifications for `slot`.
  void unwatchController(ModelSlotId slot, Controller ctrl) {
    debug assertMainThread();
    assert(ctrl !is null, "controller must not be null");
    assert(isAlive(slot), "model slot is not alive");
    fSlots[slot.index].controllers.removeFirst(ctrl);
  }

  /// Subscribes `sys` to dirty notifications for `slot`.
  void watchSystem(ModelSlotId slot, WidgetSystem sys) {
    debug assertMainThread();
    assert(sys !is null, "system must not be null");
    assert(isAlive(slot), "model slot is not alive");
    fSlots[slot.index].systems.addUnique(sys);
  }

  /// Unsubscribes `sys` from dirty notifications for `slot`.
  void unwatchSystem(ModelSlotId slot, WidgetSystem sys) {
    debug assertMainThread();
    assert(sys !is null, "system must not be null");
    assert(isAlive(slot), "model slot is not alive");
    fSlots[slot.index].systems.removeFirst(sys);
  }

  /// Subscribes a widget-owned view callback to dirty notifications.
  void watchWidgetView(
    ModelSlotId slot,
    Widget owner,
    ViewUpdateCallback cb
  ) {
    debug assertMainThread();
    assert(owner !is null, "owner widget must not be null");
    assert(cb !is null, "callback must not be null");
    assert(isAlive(slot), "model slot is not alive");
    fSlots[slot.index].views.addUnique(ViewWatch(owner, cb));
  }

  /// Subscribes a controller-owned view callback to dirty notifications.
  void watchControllerView(
    ModelSlotId slot,
    Controller owner,
    ViewUpdateCallback cb
  ) {
    debug assertMainThread();
    assert(owner !is null, "owner controller must not be null");
    assert(cb !is null, "callback must not be null");
    assert(isAlive(slot), "model slot is not alive");
    fSlots[slot.index].views.addUnique(ViewWatch(cast(Object) owner, cb));
  }

  /// Subscribes a system-owned view callback to dirty notifications.
  void watchSystemView(ModelSlotId slot, ViewUpdateCallback cb) {
    debug assertMainThread();
    assert(cb !is null, "callback must not be null");
    assert(isAlive(slot), "model slot is not alive");
    fSlots[slot.index].views.addUnique(ViewWatch(null, cb));
  }

package(yguilib):
  /// Disposes widget-owned models and removes view watches owned by `w`.
  /// `w` is allowed to be null (no-op).
  void onWidgetReleased(Widget w) {
    if (w is null) {
      return;
    }
    debug assertMainThread();
    foreach (i; 1 .. fSlots.length) {
      ModelSlot slot = fSlots[i];
      if (!slot.alive) {
        continue;
      }
      if (slot.ownerKind == ModelOwnerKind.widget && slot.ownerObj is w) {
        dispose(ModelSlotId(cast(uint) i, slot.generation));
      } else {
        removeViewsByOwner(slot.views, w);
      }
    }
  }

  /// Disposes controller-owned models and removes watches owned by `c`.
  /// `c` is allowed to be null (no-op).
  void onControllerRemoved(Controller c) {
    if (c is null) {
      return;
    }
    debug assertMainThread();
    Object cObj = cast(Object) c;
    foreach (i; 1 .. fSlots.length) {
      ModelSlot slot = fSlots[i];
      if (!slot.alive) {
        continue;
      }
      if (
        slot.ownerKind == ModelOwnerKind.controller &&
        slot.ownerObj is cObj
      ) {
        dispose(ModelSlotId(cast(uint) i, slot.generation));
      } else {
        slot.controllers.removeFirst(c);
        removeViewsByOwner(slot.views, cObj);
      }
    }
  }

  /// Removes `s` from all live slot subscriptions.
  /// `s` is allowed to be null (no-op).
  void onSystemUnregistered(WidgetSystem s) {
    if (s is null) {
      return;
    }
    debug assertMainThread();
    foreach (i; 1 .. fSlots.length) {
      ModelSlot slot = fSlots[i];
      if (slot.alive) {
        slot.systems.removeFirst(s);
      }
    }
  }

  /// Marks `slotIndex` dirty if not already queued for the next drain.
  void markDirty(uint slotIndex) {
    debug assertMainThread();
    assert(
      slotIndex > 0 && slotIndex < fSlots.length,
      "markDirty slot index out of range"
    );
    ModelSlot slot = fSlots[slotIndex];
    assert(slot.alive, "markDirty on disposed slot");
    debug {
      import std.format : format;

      assert(
        !fInPresentViews,
        format(
          "model '%s' committed during presentViews()",
          shortTypeName(slot.model)
        )
      );
    }
    if (!slot.dirty) {
      slot.dirty = true;
      fDirtySlots.push(slotIndex);
    }
  }

  /// Returns true when at least one live slot is queued as dirty.
  bool hasDirtySlots() const nothrow @safe @nogc {
    return !fDirtySlots.empty;
  }

  /// Drains all currently dirty slot indices into `dst` and clears their
  /// dirty flags.
  void takeDirtySlots(ref SmallBuffer!(uint, 32) dst) {
    dst.clear();
    foreach (idx; fDirtySlots[]) {
      if (idx > 0 && idx < fSlots.length) {
        fSlots[idx].dirty = false;
      }
      dst.push(idx);
    }
    fDirtySlots.clear();
  }

  /// Collects unique observers across all live slots in `slotIndices`.
  void collectDirtyObservers(
    const(uint)[] slotIndices,
    ref SmallBuffer!(Controller, 16) controllers,
    ref SmallBuffer!(ViewWatch, 16) views,
    ref SmallBuffer!(WidgetSystem, 8) systems
  ) {
    foreach (idx; slotIndices) {
      if (idx == 0 || idx >= fSlots.length) {
        continue;
      }
      ModelSlot slot = fSlots[idx];
      if (!slot.alive) {
        continue;
      }
      foreach (ctrl; slot.controllers[]) {
        controllers.addUnique(ctrl);
      }
      foreach (view; slot.views[]) {
        views.addUnique(view);
      }
      foreach (sys; slot.systems[]) {
        systems.addUnique(sys);
      }
    }
  }

  /// Sets whether execution is currently inside `presentViews()`.
  void setInPresentViews(bool active) {
    fInPresentViews = active;
  }

  /// Returns true while inside `presentViews()`.
  bool isInPresentViews() const nothrow @safe @nogc {
    return fInPresentViews;
  }

  /// Returns comma-separated short type names of currently dirty live slots.
  string describeDirtySlots() const {
    import std.array : Appender;

    Appender!string buf;
    bool first = true;
    foreach (idx; fDirtySlots[]) {
      if (idx == 0 || idx >= fSlots.length) {
        continue;
      }
      const ModelSlot slot = fSlots[idx];
      if (!slot.alive) {
        continue;
      }
      if (!first) {
        buf.put(", ");
      }
      buf.put(shortTypeName(slot.model));
      first = false;
    }
    return buf.data;
  }

  /// Marks the calling thread as the main UI thread (debug builds only).
  void bindMainThread() {
    debug {
      import core.thread : Thread;

      Thread current = Thread.getThis();
      assert(current !is null, "ModelStore requires a D-attached thread");
      fMainThreadId = current.id;
      fHasMainThread = true;
    }
  }

  /// Clears main-thread binding (debug builds only).
  void unbindMainThread() {
    debug {
      fHasMainThread = false;
    }
  }

private:
  final class ModelSlot {
    VersionedModel model;
    ModelOwnerKind ownerKind = ModelOwnerKind.app;
    Object ownerObj;
    uint generation = 1;
    bool alive = false;
    bool dirty = false;
    SmallBuffer!(Controller, 4) controllers;
    SmallBuffer!(ViewWatch, 4) views;
    SmallBuffer!(WidgetSystem, 2) systems;
  }

  ModelHandle!T registerImpl(T : VersionedModel)(
    T model,
    ModelOwnerKind kind,
    Object ownerObj
  ) {
    uint idx;
    ModelSlot slot;
    if (!fFreeSlots.empty) {
      idx = fFreeSlots.getBack();
      fFreeSlots.popBack();
      slot = fSlots[idx];
    } else {
      idx = cast(uint) fSlots.length;
      slot = new ModelSlot();
      fSlots.push(slot);
    }
    slot.model = model;
    slot.ownerKind = kind;
    slot.ownerObj = ownerObj;
    slot.alive = true;
    slot.dirty = false;
    slot.controllers.clear();
    slot.views.clear();
    slot.systems.clear();

    const ModelSlotId id = ModelSlotId(idx, slot.generation);
    VersionedModel base = model;
    base.fStore = this;
    base.fSlot = id;
    fLiveCount++;
    return ModelHandle!T(model);
  }

  static void removeViewsByOwner(
    ref SmallBuffer!(ViewWatch, 4) views,
    Object owner
  ) {
    for (size_t i = views.length; i > 0; i--) {
      if (views[i - 1].owner is owner) {
        views.removeAt(i - 1);
      }
    }
  }

  static string shortTypeName(const VersionedModel model) {
    import std.string : lastIndexOf;

    if (model is null) {
      return "<null>";
    }
    const string fullName = typeid(model).name;
    const ptrdiff_t dot = lastIndexOf(fullName, '.');
    return dot >= 0 ? fullName[cast(size_t) (dot + 1) .. $] : fullName;
  }

  void assertMainThread() const {
    debug {
      if (fHasMainThread) {
        import core.thread : Thread;

        Thread current = Thread.getThis();
        assert(
          current !is null && current.id == fMainThreadId,
          "ModelStore used off the main UI thread"
        );
      }
    }
  }

  ReusableArray!ModelSlot fSlots;
  ReusableArray!uint fFreeSlots;
  SmallBuffer!(uint, 32) fDirtySlots;
  size_t fLiveCount = 0;
  bool fInPresentViews = false;
  debug {
    import core.thread : ThreadID;

    ThreadID fMainThreadId;
    bool fHasMainThread = false;
  }
}

// ============================================================================
// Unit Tests
// ============================================================================

unittest {
  // 1. All 4 owner scopes, isAlive, getLiveCount, getOwnerKind,
  // findSystemSlot, duplicate registration & duplicate system-type assertions.
  import core.exception : AssertError;
  import std.exception : assertThrown;
  import yguilib.controller : DefaultController;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.widget : Widget;

  static class SysModelA : VersionedModel {
    int a;
  }
  static class SysModelB : VersionedModel {
    int b;
  }
  static class SharedModel : VersionedModel {
    int v;
  }
  static class CtrlModel : VersionedModel {
    int c;
  }
  static class WidgetModel : VersionedModel {
    int w;
  }

  auto ui = new UiSystemImpl(null);
  auto ctrl = new DefaultController(ui);
  auto widget = new Widget(1);
  auto store = new ModelStore();

  assert(store.getLiveCount() == 0);
  assert(store.findSystemSlot!SysModelA().isNull);

  auto rawSys = new SysModelA();
  auto hSys = store.registerSystem(rawSys);
  assert(hSys.isAlive());
  assert(rawSys.isRegisteredInStore());
  assert(rawSys.getSlotId() == hSys.getSlotId());
  assert(store.getOwnerKind(hSys.getSlotId()) == ModelOwnerKind.system);
  assert(store.findSystemSlot!SysModelA() == hSys.getSlotId());
  assert(store.findSystemSlot!SysModelB().isNull);

  auto hSysB = store.createSystem!SysModelB();
  assert(store.findSystemSlot!SysModelB() == hSysB.getSlotId());

  auto hShared = store.registerShared(new SharedModel());
  assert(store.getOwnerKind(hShared.getSlotId()) == ModelOwnerKind.app);

  auto hShared2 = store.createShared!SharedModel();
  assert(hShared2.getSlotId() != hShared.getSlotId());

  auto hCtrl = store.registerForController(ctrl, new CtrlModel());
  assert(store.getOwnerKind(hCtrl.getSlotId()) == ModelOwnerKind.controller);
  auto hCtrl2 = store.createForController!CtrlModel(ctrl);
  assert(hCtrl2.isAlive());

  auto hWid = store.registerForWidget(widget, new WidgetModel());
  assert(store.getOwnerKind(hWid.getSlotId()) == ModelOwnerKind.widget);
  auto hWid2 = store.createForWidget!WidgetModel(widget);
  assert(hWid2.isAlive());

  assert(store.getLiveCount() == 8);

  // Duplicate registration of same instance asserts.
  assertThrown!AssertError(store.registerShared(rawSys));

  // Duplicate system model type asserts.
  assertThrown!AssertError(store.createSystem!SysModelA());
}

unittest {
  // 2. Generational slot recycling & stale handle/reader assertions.
  import core.exception : AssertError;
  import std.exception : assertThrown;

  static class GenModel : VersionedModel {
    int value;
  }

  auto store = new ModelStore();
  auto h1 = store.createShared!GenModel();
  auto r1 = h1.reader();
  const ModelSlotId id1 = h1.getSlotId();
  assert(id1.index == 1);
  assert(id1.generation == 1);
  assert(h1.isAlive() && r1.isAlive());
  assert(r1.changed());
  assert(!r1.changed());

  assert(store.dispose(id1));
  assert(!store.dispose(id1));
  assert(!h1.isAlive());
  assert(!r1.isAlive());
  assert(store.getLiveCount() == 0);

  assertThrown!AssertError(h1.get());
  assertThrown!AssertError(h1.edit());
  assertThrown!AssertError(r1.get());
  assertThrown!AssertError(r1.changed());

  // Next registration reuses index 1 with incremented generation.
  auto h2 = store.createShared!GenModel();
  const ModelSlotId id2 = h2.getSlotId();
  assert(id2.index == id1.index);
  assert(id2.generation == id1.generation + 1);
  assert(!store.isAlive(id1));
  assert(store.isAlive(id2));
  assert(!h1.isAlive() && !r1.isAlive());
  assert(h2.isAlive());
}

unittest {
  // 3. Compile-time read-only enforcement on ModelReader!T.
  static class RoModel : VersionedModel {
    int value;
  }

  auto raw = new RoModel();
  auto handle = ModelHandle!RoModel(raw);
  auto reader = handle.reader();
  RoModel m = raw;

  static assert(!__traits(compiles, reader.edit()));
  static assert(!__traits(compiles, reader.commit(m)));
  static assert(!__traits(compiles, reader.mutate((RoModel x) {})));
  static assert(!__traits(compiles, { reader.get().value = 1; }));
  static assert(!__traits(compiles, { RoModel x = reader.get(); }));
}

unittest {
  // 4. Automatic dirty marking via edit/commit, mutate, raw
  // VersionedModel.commit(); idempotency; standalone handles.

  static class DirtyModel : VersionedModel {
    int value;
  }

  auto store = new ModelStore();
  auto raw = new DirtyModel();
  auto h = store.registerShared(raw);
  SmallBuffer!(uint, 32) dirty;

  // Newly registered model starts clean.
  assert(!store.hasDirtySlots());

  // edit/commit marks dirty.
  auto m = h.edit();
  m.value = 1;
  h.commit(m);
  assert(m is null);
  assert(store.hasDirtySlots());

  // Second commit before drain is idempotent.
  h.mutate((DirtyModel dm) { dm.value = 2; });
  store.takeDirtySlots(dirty);
  assert(dirty.length == 1);
  assert(dirty[0] == h.getSlotId().index);
  assert(!store.hasDirtySlots());

  // Raw VersionedModel.commit() marks dirty.
  raw.edit();
  raw.value = 4;
  raw.commit();
  assert(store.hasDirtySlots());
  store.takeDirtySlots(dirty);
  assert(dirty.length == 1);

  // Standalone ModelHandle & ModelReader with fStore is null.
  auto standalone = new DirtyModel();
  auto sh = ModelHandle!DirtyModel(standalone);
  auto sr = sh.reader();
  assert(!standalone.isRegisteredInStore());
  assert(sh.isAlive() && sr.isAlive());
  assert(sh.getSlotId().isNull && sr.getSlotId().isNull);
  sh.mutate((DirtyModel dm) { dm.value = 10; });
  assert(sr.changed());
  assert(sr.get().value == 10);
  assert(!sr.changed());
}

unittest {
  // 5. Observer collection, deduplication, and unwatch.
  import yguilib.controller : DefaultController;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.system : WidgetSystem;
  import yguilib.widgets.widget : Widget;

  static class ObsModel : VersionedModel {
    int v;
  }
  static final class SpySystem : WidgetSystem {}

  auto ui = new UiSystemImpl(null);
  auto ctrl = new DefaultController(ui);
  auto widget = new Widget(2);
  auto sys = new SpySystem();
  auto store = new ModelStore();

  int viewCalls = 0;
  void onView() {
    viewCalls++;
  }

  auto h1 = store.createShared!ObsModel();
  auto h2 = store.createShared!ObsModel();
  const auto id1 = h1.getSlotId();
  const auto id2 = h2.getSlotId();

  store.watchController(id1, ctrl);
  store.watchController(id1, ctrl);
  store.watchController(id2, ctrl);
  store.watchSystem(id1, sys);
  store.watchSystem(id2, sys);
  store.watchWidgetView(id1, widget, &onView);
  store.watchWidgetView(id2, widget, &onView);
  store.watchSystemView(id1, &onView);

  SmallBuffer!(Controller, 16) ctrls;
  SmallBuffer!(ViewWatch, 16) views;
  SmallBuffer!(WidgetSystem, 8) syss;
  uint[2] slots = [id1.index, id2.index];
  store.collectDirtyObservers(slots[], ctrls, views, syss);
  assert(ctrls.length == 1 && ctrls[0] is ctrl);
  assert(syss.length == 1 && syss[0] is sys);
  // Two distinct ViewWatches: (widget, &onView) and (null, &onView).
  assert(views.length == 2);

  // Unwatch removes from slot 1 only.
  store.unwatchController(id1, ctrl);
  store.unwatchSystem(id1, sys);
  ctrls.clear();
  views.clear();
  syss.clear();
  uint[1] onlySlot1 = [id1.index];
  store.collectDirtyObservers(onlySlot1[], ctrls, views, syss);
  assert(ctrls.empty);
  assert(syss.empty);
  assert(views.length == 2);
}

unittest {
  // 6. Owner teardown: onWidgetReleased, onControllerRemoved,
  // onSystemUnregistered, disposeAll.
  import yguilib.controller : DefaultController;
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.system : WidgetSystem;
  import yguilib.widgets.widget : Widget;

  static class TdModel : VersionedModel {
    int v;
  }
  static final class TdSystem : WidgetSystem {}

  auto ui = new UiSystemImpl(null);
  auto ctrl = new DefaultController(ui);
  auto widget = new Widget(3);
  auto sys = new TdSystem();
  auto store = new ModelStore();

  void cb() {}

  auto hShared = store.createShared!TdModel();
  auto hCtrl = store.createForController!TdModel(ctrl);
  auto hWid = store.createForWidget!TdModel(widget);

  store.watchWidgetView(hShared.getSlotId(), widget, &cb);
  store.watchController(hShared.getSlotId(), ctrl);
  store.watchControllerView(hShared.getSlotId(), ctrl, &cb);
  store.watchSystem(hShared.getSlotId(), sys);

  // Mark widget and controller models dirty before teardown.
  hWid.mutate((TdModel m) { m.v = 1; });
  hCtrl.mutate((TdModel m) { m.v = 2; });
  assert(store.hasDirtySlots());

  store.onWidgetReleased(widget);
  assert(!hWid.isAlive());
  assert(hCtrl.isAlive() && hShared.isAlive());

  store.onControllerRemoved(ctrl);
  assert(!hCtrl.isAlive());
  assert(hShared.isAlive());
  assert(!store.hasDirtySlots());

  store.onSystemUnregistered(sys);

  SmallBuffer!(Controller, 16) ctrls;
  SmallBuffer!(ViewWatch, 16) views;
  SmallBuffer!(WidgetSystem, 8) syss;
  uint[1] sharedOnly = [hShared.getSlotId().index];
  store.collectDirtyObservers(sharedOnly[], ctrls, views, syss);
  assert(ctrls.empty);
  assert(views.empty);
  assert(syss.empty);

  store.disposeAll();
  assert(!hShared.isAlive());
  assert(store.getLiveCount() == 0);
}

unittest {
  // 7. Debug guards: commit during presentViews and off-thread commit.
  debug {
    import core.exception : AssertError;
    import core.thread : Thread;
    import std.exception : assertThrown;

    static class GuardModel : VersionedModel {
      int v;
    }

    auto store = new ModelStore();
    auto raw = new GuardModel();
    auto h = store.registerShared(raw);

    store.setInPresentViews(true);
    assert(store.isInPresentViews());
    assertThrown!AssertError(h.mutate((GuardModel m) { m.v = 1; }));
    store.setInPresentViews(false);
    assert(!store.isInPresentViews());

    store.bindMainThread();
    bool caughtOffThread = false;
    auto worker = new Thread(() {
      try {
        raw.edit();
        raw.commit();
      } catch (AssertError) {
        caughtOffThread = true;
      }
    });
    worker.start();
    worker.join();
    store.unbindMainThread();
    assert(caughtOffThread);
  }
}

unittest {
  // 8. describeDirtySlots reports short class names.
  static class AlphaModel : VersionedModel {
    int a;
  }
  static class BetaModel : VersionedModel {
    int b;
  }

  auto store = new ModelStore();
  auto hA = store.createShared!AlphaModel();
  auto hB = store.createShared!BetaModel();

  assert(store.describeDirtySlots().length == 0);
  hA.mutate((AlphaModel m) { m.a = 1; });
  assert(store.describeDirtySlots() == "AlphaModel");
  hB.mutate((BetaModel m) { m.b = 2; });
  assert(store.describeDirtySlots() == "AlphaModel, BetaModel");
}

unittest {
  // 9. ensureRegisteredForWidget registers unregistered models as widget-owned
  // and preserves existing ownership scope on already-registered models.
  import yguilib.widgets.widget : Widget;

  static class EnsureModel : VersionedModel {
    int v;
  }

  auto store = new ModelStore();
  auto widget = new Widget(4);

  auto rawWidget = new EnsureModel();
  auto hWidget = store.ensureRegisteredForWidget(widget, rawWidget);
  assert(hWidget.isAlive());
  assert(store.getOwnerKind(hWidget.getSlotId()) == ModelOwnerKind.widget);

  auto rawShared = new EnsureModel();
  auto hSharedOrig = store.registerShared(rawShared);
  auto hSharedEnsure = store.ensureRegisteredForWidget(widget, rawShared);
  assert(hSharedEnsure.getSlotId() == hSharedOrig.getSlotId());
  assert(store.getOwnerKind(hSharedEnsure.getSlotId()) == ModelOwnerKind.app);

  // Releasing widget disposes widget-owned model but leaves shared model alive.
  store.onWidgetReleased(widget);
  assert(!hWidget.isAlive());
  assert(hSharedOrig.isAlive());
}

// Dumping a registered model or its handles stops at the store, which refers
// back to every model.
unittest {
  import yguilib.internal.serhelpers : toJsonValue;

  static class DumpedModel : VersionedModel {
    int value = 7;
  }
  auto store = new ModelStore();
  auto handle = store.registerShared(new DumpedModel());
  auto reader = handle.reader();

  const modelJson = toJsonValue(handle.get());
  assert(modelJson["fields"]["value"].integer == 7);
  assert("fStore" !in modelJson["fields"]);
  assert("fStore" !in toJsonValue(handle)["fields"]);
  assert("fStore" !in toJsonValue(reader)["fields"]);
}
