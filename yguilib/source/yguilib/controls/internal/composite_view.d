/**
 * composite_view.d - Free-function helpers for composite control views,
 * controllers, entry maps, and builders without templated base classes.
 */
module yguilib.controls.internal.composite_view;

import std.typecons : Nullable;
import yguilib.model : ModelTracker, VersionedModel;
import yguilib.model_store : ModelHandle;
import yguilib.uisystem : UiRegistry, UiSystem;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.widget_view : findWidgetView, WidgetView;

package(yguilib):

/// Registers `viewWidget` with `view` if it is not already registered.
void ensureViewWidgetRegistered(WidgetView view, Widget viewWidget) {
  assert(view !is null, "view must not be null");
  assert(viewWidget !is null, "viewWidget must not be null");
  if (!view.isWidgetRegistered(viewWidget)) {
    view.registerViewWidget(viewWidget);
  }
}

/// Looks up the entry associated with `viewWidget` in `entries`.
/// `viewWidget` is allowed to be null. Returns null if `viewWidget` is null
/// or not found in `entries`.
Entry findEntry(Entry)(
  Entry[Widget] entries,
  Widget viewWidget
) if (is(typeof(null) : Entry)) {
  if (viewWidget is null) {
    return null;
  }
  if (auto p = viewWidget in entries) {
    return *p;
  }
  return null;
}

/// Returns `field` from the entry associated with `viewWidget`, or the field
/// type's `.init` value if `viewWidget` is null or unregistered.
auto entryField(string field, Entry)(
  Entry[Widget] entries,
  Widget viewWidget
) if (
  is(typeof(null) : Entry) &&
  __traits(hasMember, Entry, field) &&
  is(typeof(__traits(getMember, Entry.init, field).offsetof))
) {
  if (auto e = findEntry(entries, viewWidget)) {
    return __traits(getMember, e, field);
  }
  return typeof(__traits(getMember, Entry.init, field)).init;
}

/// Wraps `model` in a `ModelTracker!M` and binds it to `viewWidget` via `view`.
void bindCompositeModel(V, M : VersionedModel)(
  V view,
  Widget viewWidget,
  M model
) if (is(typeof(
  (V v, Widget w, ref ModelTracker!M t) { v.bindModel(w, t); }
))) {
  assert(view !is null, "view must not be null");
  assert(viewWidget !is null, "viewWidget must not be null");
  assert(model !is null, "model must not be null");
  auto tracker = ModelTracker!M(model);
  view.bindModel(viewWidget, tracker);
}

/// Updates every tracked entry in `entries`, invoking `onModelChanged` when
/// its model version changes, and clears `viewDirty` flags.
/// `onModelChanged` must not add to or remove from `entries` during iteration
/// (for example, by releasing a widget).
bool updateCompositeEntries(Entry)(
  Entry[Widget] entries,
  scope bool delegate(Entry) onModelChanged
) if (is(Entry == class)) {
  assert(onModelChanged !is null, "onModelChanged must not be null");
  bool anyUpdated = false;
  foreach (entry; entries) {
    if (entry.tracker.update()) {
      if (onModelChanged(entry)) {
        anyUpdated = true;
      }
    }
    if (entry.viewDirty) {
      entry.viewDirty = false;
      anyUpdated = true;
    }
  }
  return anyUpdated;
}

/// Finds the first `V` in `views` that has registered `viewWidget`.
/// `viewWidget` is allowed to be null. Returns null if `viewWidget` is null
/// or no matching view owns it.
V findOwningView(V : WidgetView)(WidgetView[] views, Widget viewWidget) {
  if (viewWidget is null) {
    return null;
  }
  foreach (v; views) {
    if (auto typed = cast(V) v) {
      if (typed.isWidgetRegistered(viewWidget)) {
        return typed;
      }
    }
  }
  return null;
}

/// Returns `registry` when non-null, or falls back to `ui`.
/// `registry` is allowed to be null.
UiRegistry resolveBuilderRegistry(UiSystem ui, UiRegistry registry) {
  assert(ui !is null, "ui must not be null");
  return (registry !is null) ? registry : ui;
}

/// Resolves `registry` (falling back to `ui`) and looks up `viewName`.
/// `registry` is allowed to be null. Returns null when not found.
V findBuilderView(V : WidgetView)(
  UiSystem ui,
  UiRegistry registry,
  string viewName
) {
  return findWidgetView!V(resolveBuilderRegistry(ui, registry), viewName);
}

/// The model of a composite builder: not set, or held by a `ModelTracker!M`.
struct ModelBinding(M : VersionedModel) {
  /// Binds `model` (not null).
  void setModel(M model) {
    assert(model !is null, "model must not be null");
    fTracker = ModelTracker!M(model);
  }

  /// Binds a copy of the initialized tracker `src`, so the next `update()`
  /// reports a change.
  void setTracker(ref ModelTracker!M src) {
    assert(src.getModel() !is null, "src must be initialized");
    fTracker = ModelTracker!M.from(src);
  }

  /// True when a model or tracker was set.
  bool isBound() const nothrow @safe @nogc {
    return !fTracker.isNull;
  }

  /// Returns the tracker, first binding the model of `makeDefault` when
  /// unbound. `makeDefault` is required only in that case.
  ref ModelTracker!M resolveOrCreate(scope M delegate() makeDefault) {
    if (fTracker.isNull) {
      assert(makeDefault !is null, "makeDefault must not be null");
      setModel(makeDefault());
    }
    return fTracker.get;
  }

  /// Returns the tracker; asserts with `message` that it is bound.
  ref ModelTracker!M require(string message) {
    assert(!fTracker.isNull, message);
    return fTracker.get;
  }

private:
  Nullable!(ModelTracker!M) fTracker;
}

/// The model of a composite builder: not set, or held for registration with
/// a `ModelStore` as a widget-owned model when not already registered.
struct ModelHandleBinding(M : VersionedModel) {
  /// Binds `model` (not null).
  void setModel(M model) {
    assert(model !is null, "model must not be null");
    fModel = model;
  }

  /// Binds the model referenced by `handle` (must be alive).
  void setHandle(ModelHandle!M handle) {
    assert(handle.isAlive(), "handle must be alive");
    fModel = handle.rawModel();
  }

  /// Transitional: binds the model of initialized tracker `src`.
  void setTracker(ref ModelTracker!M src) {
    assert(src.getModel() !is null, "src must be initialized");
    fModel = src.getSharedModel();
  }

  /// True when a model, handle, or tracker was set.
  bool isBound() const nothrow @safe @nogc {
    return fModel !is null;
  }

  /// Returns the raw model; asserts with `message` that it is bound.
  M requireRaw(string message) {
    assert(fModel !is null, message);
    return fModel;
  }

  /// Resolves the model (calling `makeDefault` when unbound) and ensures it
  /// is registered for `owner` when `ui.getModelStore()` is non-null.
  ModelHandle!M resolveOrCreateForWidget(
    UiSystem ui,
    Widget owner,
    scope M delegate() makeDefault
  ) {
    assert(ui !is null, "ui must not be null");
    assert(owner !is null, "owner must not be null");
    if (fModel is null) {
      assert(makeDefault !is null, "makeDefault must not be null");
      setModel(makeDefault());
    }
    return ensureRegistered(ui, owner, fModel);
  }

  /// Asserts with `message` that a model is bound, and ensures it is
  /// registered for `owner` when `ui.getModelStore()` is non-null.
  ModelHandle!M requireForWidget(
    UiSystem ui,
    Widget owner,
    string message
  ) {
    assert(ui !is null, "ui must not be null");
    assert(owner !is null, "owner must not be null");
    assert(fModel !is null, message);
    return ensureRegistered(ui, owner, fModel);
  }

private:
  M fModel;

  static ModelHandle!M ensureRegistered(UiSystem ui, Widget owner, M model) {
    if (auto store = ui.getModelStore()) {
      return store.ensureRegisteredForWidget(owner, model);
    }
    return ModelHandle!M(model);
  }
}

unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.widgets.widget_view : WidgetViewBase;

  final class DummyModel : VersionedModel {
    int count = 0;
  }

  final class DummyEntry {
    ModelTracker!DummyModel tracker;
    Widget part;
    string label;
    int tag = 0;
    bool viewDirty = false;

    this(ref ModelTracker!DummyModel tracker) {
      this.tracker = ModelTracker!DummyModel.from(tracker);
    }

    int helperMethod() {
      return 1;
    }
  }

  final class DummyView : WidgetViewBase {
    DummyEntry[Widget] entries;
    int bindCalls = 0;
    bool onChangedResult = true;

    void bindModel(Widget viewWidget, ref ModelTracker!DummyModel tracker) {
      ensureViewWidgetRegistered(this, viewWidget);
      if (auto existing = findEntry(entries, viewWidget)) {
        existing.tracker = ModelTracker!DummyModel.from(tracker);
      } else {
        entries[viewWidget] = new DummyEntry(tracker);
      }
      bindCalls++;
    }

    override void unregisterViewWidget(Widget viewWidget) {
      entries.remove(viewWidget);
      super.unregisterViewWidget(viewWidget);
    }

    override void update() {
      updateCompositeEntries(entries, (DummyEntry e) {
        return onChangedResult;
      });
    }
  }

  final class UnrelatedView : WidgetViewBase {
    override void update() {
    }
  }

  struct ValueEntry {
    ModelTracker!DummyModel tracker;
    bool viewDirty = false;
  }

  auto ui = new UiSystemImpl(null);
  auto w1 = ui.makeWidget();
  auto w2 = ui.makeWidget();
  auto part1 = ui.makeWidget();
  auto view = new DummyView();
  auto otherView = new DummyView();
  auto unrelatedView = new UnrelatedView();
  auto model = new DummyModel();

  ValueEntry[Widget] valueEntries;
  static assert(!__traits(compiles,
    updateCompositeEntries(valueEntries, (ValueEntry e) => true)
  ));
  static assert(!__traits(compiles,
    entryField!"helperMethod"(view.entries, w1)
  ));
  static assert(!__traits(compiles,
    bindCompositeModel(unrelatedView, w1, model)
  ));

  ensureViewWidgetRegistered(view, w1);
  assert(view.isWidgetRegistered(w1));
  ensureViewWidgetRegistered(view, w1);
  assert(view.isWidgetRegistered(w1));
  ensureViewWidgetRegistered(unrelatedView, w1);

  bindCompositeModel(view, w1, model);
  assert(view.bindCalls == 1);
  auto e1 = findEntry(view.entries, w1);
  assert(e1 !is null);
  e1.part = part1;
  e1.label = "hello";
  e1.tag = 42;

  assert(findEntry(view.entries, null) is null);
  assert(findEntry(view.entries, w2) is null);
  assert(entryField!("part")(view.entries, w1) is part1);
  assert(entryField!("label")(view.entries, w1) == "hello");
  assert(entryField!("tag")(view.entries, w1) == 42);
  assert(entryField!("part")(view.entries, w2) is null);
  assert(entryField!("label")(view.entries, null) is null);
  assert(entryField!("tag")(view.entries, w2) == 0);
  assert(entryField!("tag")(view.entries, null) == 0);

  // Skips null slots and unrelated WidgetView subclasses even if registered
  WidgetView[] views = [null, unrelatedView, otherView, view];
  assert(findOwningView!DummyView(views, w1) is view);
  assert(findOwningView!DummyView(views, w2) is null);
  assert(findOwningView!DummyView(views, null) is null);

  view.update();
  view.update();

  // Re-binding an already-bound widget reuses its entry and triggers update
  auto model2 = new DummyModel();
  bindCompositeModel(view, w1, model2);
  assert(view.bindCalls == 2);
  assert(findEntry(view.entries, w1) is e1);
  assert(e1.part is part1);
  assert(e1.tracker.getModel() is model2);
  view.update();
  view.update();

  auto editable = e1.tracker.edit();
  editable.count = 7;
  e1.tracker.commit(editable);
  view.update();

  // onModelChanged returning false keeps update() false unless viewDirty
  view.onChangedResult = false;
  editable = e1.tracker.edit();
  editable.count = 8;
  e1.tracker.commit(editable);
  view.update();

  editable = e1.tracker.edit();
  editable.count = 9;
  e1.tracker.commit(editable);
  e1.viewDirty = true;
  view.update();
  assert(!e1.viewDirty);
  view.update();

  // Unregistering null or unknown widget is a safe no-op
  view.unregisterViewWidget(null);
  view.unregisterViewWidget(w2);
  assert(view.isWidgetRegistered(w1));

  // Verify unregister removes entry and base registration
  view.unregisterViewWidget(w1);
  assert(!view.isWidgetRegistered(w1));
  assert(findEntry(view.entries, w1) is null);
}

unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.object_registry : ObjectRegistry;
  import yguilib.widgets.widget_view : WidgetViewController;

  final class DummyRegistry : UiRegistry {
    ObjectRegistry!WidgetViewController ctrls;
    ObjectRegistry!WidgetView views;

    this() {
      ctrls = new ObjectRegistry!WidgetViewController();
      views = new ObjectRegistry!WidgetView();
    }

    override ObjectRegistry!WidgetViewController
    getWidgetViewControllers() {
      return ctrls;
    }

    override ObjectRegistry!WidgetView getWidgetViews() {
      return views;
    }
  }

  auto ui = new UiSystemImpl(null);
  auto customReg = new DummyRegistry();
  assert(resolveBuilderRegistry(ui, null) is ui);
  assert(resolveBuilderRegistry(ui, customReg) is customReg);
}

unittest {
  static final class BoundModel : VersionedModel {}

  auto first = new BoundModel();
  auto second = new BoundModel();

  ModelBinding!BoundModel binding;
  assert(!binding.isBound());
  binding.setModel(first);
  assert(binding.isBound());
  assert(binding.require("unbound").getModel() is first);
  assert(binding.resolveOrCreate(null).getModel() is first);

  auto src = ModelTracker!BoundModel(second);
  assert(src.update());
  binding.setTracker(src);
  assert(binding.require("unbound").getModel() is second);
  // The copy has not seen the version; the returned tracker is the stored one.
  assert(binding.require("unbound").update());
  assert(!binding.require("unbound").update());

  ModelBinding!BoundModel lazyBinding;
  int made = 0;
  BoundModel makeDefault() {
    made++;
    return first;
  }
  assert(lazyBinding.resolveOrCreate(&makeDefault).getModel() is first);
  assert(lazyBinding.isBound());
  assert(lazyBinding.resolveOrCreate(&makeDefault).getModel() is first);
  assert(made == 1);
}

unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.object_registry : ObjectRegistry;
  import yguilib.widgets.widget_view : WidgetViewBase,
    WidgetViewController;

  static final class FoundView : WidgetViewBase {
    override void update() {
    }
  }

  static final class OtherRegistry : UiRegistry {
    ObjectRegistry!WidgetViewController ctrls;
    ObjectRegistry!WidgetView views;

    this() {
      ctrls = new ObjectRegistry!WidgetViewController();
      views = new ObjectRegistry!WidgetView();
    }

    override ObjectRegistry!WidgetViewController
    getWidgetViewControllers() {
      return ctrls;
    }

    override ObjectRegistry!WidgetView getWidgetViews() {
      return views;
    }
  }

  auto ui = new UiSystemImpl(null);
  auto custom = new OtherRegistry();
  auto inUi = new FoundView();
  auto inCustom = new FoundView();
  ui.getWidgetViews().register("test.found", inUi);
  custom.getWidgetViews().register("test.found", inCustom);

  assert(findBuilderView!FoundView(ui, null, "test.found") is inUi);
  assert(findBuilderView!FoundView(ui, custom, "test.found") is inCustom);
  assert(findBuilderView!FoundView(ui, custom, "test.missing") is null);
}

unittest {
  import yguilib.internal.uisystem_impl : UiSystemImpl;
  import yguilib.model_store : ModelOwnerKind;

  static final class HandleBoundModel : VersionedModel {}

  auto ui = new UiSystemImpl(null);
  auto store = ui.getModelStore();
  auto owner = ui.makeWidget();
  auto m1 = new HandleBoundModel();
  auto m2 = new HandleBoundModel();

  ModelHandleBinding!HandleBoundModel b;
  assert(!b.isBound());
  b.setModel(m1);
  assert(b.isBound());
  assert(b.requireRaw("unbound") is m1);
  auto h1 = b.requireForWidget(ui, owner, "unbound");
  assert(h1.isAlive() && !h1.getSlotId().isNull);
  assert(store.getOwnerKind(h1.getSlotId()) == ModelOwnerKind.widget);

  auto sharedHandle = store.registerShared(m2);
  b.setHandle(sharedHandle);
  auto h2 = b.requireForWidget(ui, owner, "unbound");
  assert(h2.getSlotId() == sharedHandle.getSlotId());
  assert(store.getOwnerKind(h2.getSlotId()) == ModelOwnerKind.app);

  auto m3 = new HandleBoundModel();
  auto tr = ModelTracker!HandleBoundModel(m3);
  b.setTracker(tr);
  assert(b.requireRaw("unbound") is m3);

  ModelHandleBinding!HandleBoundModel lazyB;
  int created = 0;
  auto hLazy = lazyB.resolveOrCreateForWidget(ui, owner, () {
    created++;
    return new HandleBoundModel();
  });
  assert(created == 1 && hLazy.isAlive() && !hLazy.getSlotId().isNull);
  auto hLazy2 = lazyB.resolveOrCreateForWidget(ui, owner, () {
    created++;
    return new HandleBoundModel();
  });
  assert(created == 1 && hLazy2.getSlotId() == hLazy.getSlotId());
}
