# Phase 01: `yguilib.model_store` Core & `VersionedModel` Back-Link

Part of `plans/uisystem-pipeline-phase2.md`.

## Objective

Create the standalone `yguilib.model_store` module implementing generational
slots, ownership scopes, compile-time read/write handles (`ModelHandle!T`,
`ModelReader!T`), zero-GC dirty/observer tracking, and owner teardown, and add
the `package(yguilib)` back-link on `VersionedModel` so `commit()` marks
registered slots dirty automatically.

## Prerequisites & Conventions

- Read `codestyle.md` before writing code:
  - Max 80-char lines, 2-space indent, `{` on same line.
  - No overloaded functions/methods (except `this`, `~this`, `op*`).
  - No default parameter values.
  - No `out` parameters; no `@property` except `length`/`empty`/`front`/
    `capacity`.
  - Section visibility labels (`public`, `protected:`, `package(yguilib):`,
    `private:`) — never per-declaration visibility attributes.
  - Single non-`@disable` constructor (`<= 3` params) per struct/class;
    assert non-null reference args; add `invariant` blocks for non-null
    fields; document any nullable args/returns as `allowed to be null`.
  - Scoped imports for heavy `std.*` modules (`std.format`, `std.conv`, etc.).
- Hot-path containers come from `yguilib.internal.allochelpers`
  (`SmallBuffer`, `ReusableArray`). Note: `SmallBuffer` and `ReusableArray`
  have `@disable this(this)`, so store `private final class ModelSlot` inside
  `ReusableArray!ModelSlot` (allocated once per slot and recycled via
  `fFreeSlots`), allowing each `ModelSlot` to embed inline `SmallBuffer`
  observer lists with zero hot-path allocations.

## Changes

### 1. `yguilib/source/yguilib/model.d`

Add `package(yguilib)` back-link fields and read-only slot inspection on
`VersionedModel` (without changing `ModelTracker!T` behavior):

- Import `ModelSlotId`, `ModelStore`, `nullModelSlotId` from
  `yguilib.model_store` (be mindful of circular imports: `model.d` only needs
  `ModelStore` type + `markDirty` and `ModelSlotId` value type; D handles
  mutual module imports cleanly when there are no static constructors).
- Public accessors on `VersionedModel`:
  - `ModelSlotId getSlotId() const nothrow @safe @nogc` — returns `fSlot`
    (`nullModelSlotId` when unregistered).
  - `bool isRegisteredInStore() const nothrow @safe @nogc` — returns
    `fStore !is null && !fSlot.isNull`.
- `package(yguilib):` fields on `VersionedModel`:
  - `ModelStore fStore;` (allowed to be null when unregistered/standalone).
  - `ModelSlotId fSlot = nullModelSlotId;`
- In `VersionedModel.commit()`:
  ```d
  void commit() {
    assert(editStarted, "changes not previously declared");
    fModelVersion += 1;
    editStarted = false;
    if (fStore !is null) {
      fStore.markDirty(fSlot.index);
    }
  }
  ```

### 2. New Module: `yguilib/source/yguilib/model_store.d`

Define the public API and internal engine in `module yguilib.model_store;`:

#### Value Types & Enums

- `struct ModelSlotId`:
  - `uint index;` (`0` = null sentinel; live slots start at `1`)
  - `uint generation;` (`0` = null sentinel; live generations start at `1`,
    skipping `0` on wrap)
  - `bool isNull() const nothrow @safe @nogc pure { return index == 0; }`
- `enum ModelSlotId nullModelSlotId = ModelSlotId(0, 0);`
- `enum ModelOwnerKind { system, app, controller, widget }`
- `alias ViewUpdateCallback = void delegate();`
- `struct ViewWatch`:
  - `Object owner;` (allowed to be null for `system`-owned view callbacks;
    otherwise a `Widget` or `Controller`)
  - `ViewUpdateCallback callback;`
  - `bool opEquals(in ViewWatch rhs) const nothrow @safe @nogc`:
    compares `owner is rhs.owner && callback == rhs.callback`.

#### Compile-Time Read/Write Handles

- `struct ModelHandle(T : VersionedModel)`:
  - `@disable this();`
  - Single constructor `this(T model)`:
    - `assert(model !is null, "model must not be null");`
    - Picks up `fStore = model.fStore; fSlot = model.fSlot;` automatically so
      both standalone (`new M()`, `fStore is null`) and registered models work
      with a single constructor!
  - `invariant { assert(fModel !is null); }`
  - `bool isAlive() const nothrow @safe @nogc`:
    returns `fStore is null ? true : fStore.isAlive(fSlot)`.
  - `ModelSlotId getSlotId() const nothrow @safe @nogc`: returns `fSlot`.
  - `const(T) get() const`: `assertAlive(); return fModel;`
  - `T edit()`: `assertAlive(); fModel.edit(); return fModel;`
  - `void commit(ref T m)`:
    `assertAlive(); assert(m is fModel, "commit model mismatch");`
    `fModel.commit(); m = null;`
  - `void mutate(scope void delegate(T) fn)`:
    `assert(fn !is null, "fn must not be null");`
    `auto m = edit(); fn(m); commit(m);`
  - `ModelReader!T reader() const`:
    `assertAlive(); return ModelReader!T(fModel);`
  - Private `assertAlive() const`:
    `assert(isAlive(), "ModelHandle used after model was disposed");`
  - Private fields: `T fModel;`, `ModelStore fStore;`,
    `ModelSlotId fSlot = nullModelSlotId;`.

- `struct ModelReader(T : VersionedModel)`:
  - **No `edit()`, `commit()`, `mutate()`, or mutable `T` getter** (enforced
    at compile time).
  - `@disable this();`
  - Single constructor `this(const T model)`:
    - `assert(model !is null, "model must not be null");`
    - Stores `fModel = model; fStore = model.fStore; fSlot = model.fSlot;`.
  - `invariant { assert(fModel !is null); }`
  - `bool isAlive() const nothrow @safe @nogc`:
    returns `fStore is null ? true : fStore.isAlive(fSlot)`.
  - `ModelSlotId getSlotId() const nothrow @safe @nogc`: returns `fSlot`.
  - `const(T) get() const`: `assertAlive(); return fModel;`
  - `bool changed()`:
    `assertAlive();`
    compares `fModel.getModelVersion() != fLastSeen`; if changed, updates
    `fLastSeen` and returns `true`, else `false`.
  - Private `assertAlive() const`:
    `assert(isAlive(), "ModelReader used after model was disposed");`
  - Private fields: `const(T) fModel;`, `const(ModelStore) fStore;`,
    `ModelSlotId fSlot = nullModelSlotId;`, `ModelVersion fLastSeen = 0;`.

#### `final class ModelStore`

- Constructor `this()`:
  - Pushes one dummy sentinel `new ModelSlot()` at index `0` into `fSlots` so
    slot index `0` is permanently reserved for `nullModelSlotId`.
- Registration (explicit owner scopes, no overloads):
  - `ModelHandle!T registerSystem(T : VersionedModel)(T model)`
  - `ModelHandle!T registerShared(T : VersionedModel)(T model)`
  - `ModelHandle!T registerForController(T : VersionedModel)(Controller owner,
    T model)`
  - `ModelHandle!T registerForWidget(T : VersionedModel)(Widget owner, T model)`
  - Convenience factories for default-constructible `T`
    (`if (is(typeof(new T())))`):
    - `ModelHandle!T createSystem(T : VersionedModel)()`
    - `ModelHandle!T createShared(T : VersionedModel)()`
    - `ModelHandle!T createForController(T : VersionedModel)(Controller owner)`
    - `ModelHandle!T createForWidget(T : VersionedModel)(Widget owner)`
  - Registration assertions:
    - `debug assertMainThread();`
    - `assert(model !is null)`
    - `assert(!model.isRegisteredInStore(), "model already registered")`
    - `owner !is null` for `controller` / `widget` scopes
    - For `registerSystem!T`: assert no other live `system` slot already holds
      exact `typeid(T)` (keeps `findSystemSlot!T()` unambiguous).
  - Newly registered slots start with `dirty = false` (initial state is
    explicitly set up; only subsequent `commit()` marks dirty).
- Lookup & disposal:
  - `bool isAlive(ModelSlotId id) const nothrow @safe @nogc`
  - `ModelOwnerKind getOwnerKind(ModelSlotId id) const` (asserts `isAlive(id)`)
  - `ModelSlotId findSystemSlot(T : VersionedModel)() const` — scans live
    `system` slots for `typeid(slot.model) is typeid(T)`, returns
    `nullModelSlotId` if not found.
  - `size_t getLiveCount() const nothrow @safe @nogc`
  - `bool dispose(ModelSlotId id)` — returns `false` if `!isAlive(id)`.
    Otherwise clears `model.fStore = null; model.fSlot = nullModelSlotId;`,
    clears slot's model, owner, `dirty`, subscriber buffers, removes
    `id.index` from `fDirtySlots`, increments `slot.generation` (wrapping
    `0 -> 1`), sets `slot.alive = false`, decrements `fLiveCount`, pushes
    `id.index` to `fFreeSlots`, returns `true`.
  - `void disposeAll()` — disposes all live slots cleanly.
- Subscriptions (all take `ModelSlotId slot` first, assert `isAlive(slot)`,
  deduplicate via `addUnique`, `debug assertMainThread()`):
  - `void watchController(ModelSlotId slot, Controller ctrl)` (`ctrl !is null`)
  - `void unwatchController(ModelSlotId slot, Controller ctrl)`
  - `void watchSystem(ModelSlotId slot, WidgetSystem sys)` (`sys !is null`)
  - `void unwatchSystem(ModelSlotId slot, WidgetSystem sys)`
  - `void watchWidgetView(ModelSlotId slot, Widget owner,
    ViewUpdateCallback cb)` (`owner !is null`, `cb !is null`)
  - `void watchControllerView(ModelSlotId slot, Controller owner,
    ViewUpdateCallback cb)` (`owner !is null`, `cb !is null`)
  - `void watchSystemView(ModelSlotId slot, ViewUpdateCallback cb)`
    (`cb !is null`; `owner = null`)
- `package(yguilib):` lifecycle, dirty tracking, and debug guards:
  - `void onWidgetReleased(Widget w)` — if `w is null`, return. Disposes all
    live `ModelOwnerKind.widget` slots with `ownerObj is w`, and removes any
    `ViewWatch` with `owner is w` from all remaining live slots.
  - `void onControllerRemoved(Controller c)` — if `c is null`, return.
    Disposes all live `ModelOwnerKind.controller` slots with
    `ownerObj is cast(Object) c`, and removes `c` from `controllers` and
    `views` (`owner is cast(Object) c`) on all remaining live slots.
  - `void onSystemUnregistered(WidgetSystem s)` — if `s is null`, return.
    Removes `s` from `systems` on all live slots.
  - `void markDirty(uint slotIndex)`:
    - `debug assertMainThread();`
    - Asserts valid live slot index.
    - `debug assert(!fInPresentViews, ...)` including the model's type name.
    - If `!slot.dirty`: sets `slot.dirty = true; fDirtySlots.push(slotIndex);`.
  - `bool hasDirtySlots() const nothrow @safe @nogc`
  - `void takeDirtySlots(ref SmallBuffer!(uint, 32) dst)` — copies `fDirtySlots`
    into `dst`, clears `slot.dirty = false` for each, clears `fDirtySlots`.
  - `void collectDirtyObservers(const(uint)[] slotIndices,
    ref SmallBuffer!(Controller, 16) controllers,
    ref SmallBuffer!(ViewWatch, 16) views,
    ref SmallBuffer!(WidgetSystem, 8) systems)` — for each live slot in
    `slotIndices`, adds each subscribed controller/view/system via `addUnique`.
  - `void setInPresentViews(bool active)` / `bool isInPresentViews() const`
  - `string describeDirtySlots() const` — comma-separated short type names of
    currently dirty live slots for cycle assertion messages.
  - `void bindMainThread()` / `void unbindMainThread()` (using `core.thread`
    under `debug`, matching `MessageBus`).

## Unit Tests (`yguilib/source/yguilib/model_store.d`)

Add thorough `unittest` blocks covering:
1. All 4 owner scopes (`register*` + `create*`), `isAlive`, `getLiveCount`,
   `getOwnerKind`, `findSystemSlot!T`, duplicate registration assertion,
   duplicate system-type registration assertion.
2. Generational slot recycling: `dispose(id)` increments generation, reuses
   slot index on next registration, old `ModelHandle`/`ModelReader` report
   `!isAlive()` and throw `AssertError` on `.get()`/`.edit()`/`.changed()`.
3. Compile-time read-only enforcement on `ModelReader!T`:
   `static assert(!__traits(compiles, reader.edit()));`
   `static assert(!__traits(compiles, reader.commit(m)));`
   `static assert(!__traits(compiles, { reader.get().value = 1; }));`
4. Automatic dirty marking: committing via `ModelHandle.edit/commit`,
   `ModelHandle.mutate`, `ModelTracker`, or raw `VersionedModel.commit()`
   marks the slot dirty once (idempotent if committed twice before drain);
   standalone `ModelHandle!T(new M())` / `ModelReader!T(new M())` work with
   `fStore is null`.
5. Observer collection & deduplication: two dirty slots watched by the same
   controller/view/system yield each observer once; `unwatchController` and
   `unwatchSystem` remove cleanly.
6. Owner teardown: `onWidgetReleased`, `onControllerRemoved`,
   `onSystemUnregistered`, and `disposeAll` dispose owned models, remove dirty
   entries for disposed slots, and drop owned subscriptions on surviving slots.
7. Debug guards: `setInPresentViews(true)` causes `commit()` on a registered
   model to throw `AssertError`; `bindMainThread()` causes a worker `Thread`
   calling `commit()` to throw `AssertError` (caught in the worker thread).
8. `describeDirtySlots()` reports dirty model class names.

## Verification

Run:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
Confirm all static checks, C tests, and D tests (`yguilib`, `yvidtrim`,
`guidemo`, `helloworld`) pass with 0 warnings/violations.
