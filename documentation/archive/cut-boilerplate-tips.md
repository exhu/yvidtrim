# Tips for Cutting Boilerplate in yguilib

Practical ways to reduce controller/model/view boilerplate in `yguilib`
while keeping its core properties: deterministic single-threaded execution,
no hidden observer graphs, and explicit phase boundaries.

Ordered from smallest and safest to largest architectural simplification.

## 1. Make `updateView()` Return `void`

`Controller.updateView()` currently returns `bool`, and almost every
controller just ends with `return true;`. In practice, returning `true` does
not force layout or render:

- `UiSystemImpl.renderIfNeeded()` runs `pipeline.updateAndRender()` whenever
  `needRender || treeNeedsRender`.
- Inside `WidgetSystemPipeline.updateAndRenderTree()`:
  - `preLayout` always runs when `updateAndRender()` is entered.
  - `layout` / `postLayout` run only when `root.isTreeLayoutDirty()` (or
    `fLastVisibleWidgets.length == 0`).
  - `render` / `swapBuffers` run only when `root.isTreeDirty()`.

So returning `true` without marking a widget dirty via `Widget.update(...)`
only runs `preLayout`. Making `Controller.updateView()` (and optionally
`WidgetView.update()`) return `void`:

- Removes dead `return true;` boilerplate across controllers and views.
- Stops the API from implying that the return value controls rendering.

References:
- `yguilib/source/yguilib/controller.d` (`DefaultController.updateView`)
- `yguilib/source/yguilib/internal/uisystem_impl.d` (`renderIfNeeded`)
- `yguilib/source/yguilib/widgets/internal/system_pipeline.d`
  (`updateAndRenderTree`)

## 2. Auto-Schedule `update()` on `commit()` for Shared Models

Today, mutating a shared model requires two separate steps that are easy to
get wrong:

1. Calling `edit()`, mutating fields, and calling `commit()`.
2. Remembering to return `Effects.withUpdate()` (or call `requestUpdate()`).

If a controller accidentally returns `Effects.withView()` instead of
`Effects.withUpdate()`, other views sharing that model stay stale until an
unrelated update broadcast happens.

Because `AppEvent.makeNoRepeatUpdate()` is already deduplicated in the
message bus, shared models can carry an optional `onCommit` callback wired
once to `sendAppEvent(AppEvent.makeNoRepeatUpdate())`:

- Every `commit()` on a shared model automatically schedules Phase 2a
  `update()` on all active controllers.
- Multiple `commit()` calls in the same step collapse into a single
  `update()` pass.
- Private view-only models leave the callback unset so they never trigger
  global broadcasts.

Guardrail: keep the existing rule that shared models must not be mutated
during `updateView()`. In debug builds, `edit()` can assert `!inUpdateView`.

## 3. Add a Scoped `mutate` / `editWith` Helper

Manual `edit()` / `commit()` pairing repeats across setters and handlers:

```d
auto m = fTracker.edit();
m.value = next;
fTracker.commit(m);
```

A small helper eliminates the ceremony and ensures `commit()` is not
forgotten on early returns:

```d
fTracker.editWith((m) {
  m.value = next;
});
```

A conditional variant (e.g. `commitIf(bool changed)`) can also enforce the
"skip `commit()` when unchanged" rule automatically.

Reference:
- `yguilib/source/yguilib/model.d` (`VersionedModel`, `ModelTracker`)

## 4. Replace Repetitive `tracker.update()` Checks with Small Helpers

Views and controllers often repeat blocks of:

```d
if (fTrackerA.update()) {
  ...
}
if (fTrackerB.update()) {
  ...
}
```

A lightweight pull-based helper (staying inside `ModelTracker`, with no
hidden subscription graph) cuts repetition and reduces the risk of sharing
one `ModelTracker` between two views:

```d
fFooTracker.onChange((const FooModel m) {
  label.setCaption(m.text);
});
```

This keeps version checking local to each view, skips widget writes when
nothing changed, and avoids listener lifetime / dangling-observer bugs.

## 5. Simplify `Effects` Once #2 Is Adopted

If shared models auto-request `update()` on `commit()`, most `handleEvent`,
`onTimer`, and `onFrame` methods no longer need to decide between
`Effects.withUpdate()` and `Effects.withView()`. `Effects` shrinks mostly to:

- `view`: for private/non-model display state (hover, local animation,
  window redraw).
- `quit`: to exit the event loop.

## What to Keep

Keep **Phase 3 (`updateView()`)** as a separate pass after Phase 2a
(`update()`) and Phase 2b (`onTimer()` / `onFrame()`):

```
handleEvent -> update (2a) -> onTimer / onFrame (2b) -> updateView (3)
            -> preLayout -> layout -> postLayout -> render
```

The phase barrier is inexpensive (a version integer comparison per
`ModelTracker`) and guarantees that all model mutations in a step settle
before any view pulls values into widgets.
