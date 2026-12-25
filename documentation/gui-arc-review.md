# yguilib architecture review

Compares `yguilib` with current GUI libraries and answers follow-up questions
about the first round of suggestions. It is based on reading the code; nothing
was profiled, so performance items say what work is done, not what it costs.
Code marked "proposed" does not exist yet.

## Summary

| Topic               | Recommendation                                       |
|---------------------|------------------------------------------------------|
| Setters             | Dropped. Keep "assign, then one `update()`"; the      |
|                     | compare helper and missed-`update()` checker are done|
| Bindings            | Can work without subscriptions, but not needed now   |
| Keyed child lists   | Defer until a list can reorder with live row state   |
| `Behavior`          | Not taken up: controls are composites (section 4)    |
| Sink as paint offset| Done (`Widget.contentOffset`)                        |
| Shared frame clock  | Done (`requestFrame(maxFps)`, `onFrame`)             |
| Layout boundaries   | Start with "size unchanged, so stop"                 |
| Rect batching       | Profile first; clipping must be solved with it       |
| Theming             | Done: dark and light, switched live (section 8.2)    |

Sections 1-7 answer the questions. Section 8 lists the remaining points and
section 9 gives an order of work.

## 1. Setters or "assign, then update"

**Your rule is the better fit, so I withdraw the setter suggestion.** With
setters there would be two ways to change a widget (the fields stay public),
and a batch of changes would mark the widget once per field. One rule is easier
to learn and to search for:

1. A view sees a new model version (`ModelTracker.update()`).
2. It assigns widget fields directly.
3. It calls `Widget.update(scope)` once, with the widest scope needed.

Two gaps remain in how the rule works today.

### 1.1 The comparison needs a home

A model version says that *something* changed. `MainModel` holds both
`positionUs` and `exportTitle`, so playback gives it new versions continually.
If `syncWidgets()` assigned and marked without comparing, each position change
would redraw and re-lay out everything.

That is why `updateCaption` exists. It is really a setter with marking inside.

**Done** in `yguilib.widgets.widget_sync`: one shared `updateCaption` replaced
the copies in the app and guidemo, and it is built on a helper that compares and
assigns but never marks:

```d
/// Assigns `value` to `field`; returns true if it differed.
bool assignIfChanged(T, V)(ref T field, V value) if (is(V : T)) {
  if (field == value) {
    return false;
  }
  field = value;
  return true;
}
```

One change and a batch then look the same:

```d
auto label = w.components.textLabel;
bool changed = assignIfChanged(label.caption, m.exportTitle);
changed |= assignIfChanged(label.color, titleColor);
if (changed) {
  w.update(WidgetUpdateScope.content);
}
```

Use `|=`, not `||`, which would skip later assignments.

Splitting models by how often they change also helps. Moving `positionUs` and
similar fields to a `PlaybackModel` would stop playback from re-syncing dialogs
and export labels. `OptionsModel` is already separate in this way.

### 1.2 A forgotten `update()` is traceable, but often hidden

You are right that this error can be found. Today, though, it is easy to miss:

- Any dirty widget repaints the whole window, so a forgotten `visuals` mark
  looks fine as soon as something else redraws. During playback that is
  constantly.
- New widgets start dirty, so a test must render once, or clear the flags,
  before it can notice a missing mark.
- A scope that is too narrow (`visuals` where `layout` was needed) fails only
  until the next layout.

**Done** in `yguilib.widgets.update_checker`. Debug builds run it on every loop
step and log an error; yguilib's own tests assert. A view test can call
`settle(root)`, change the model, update the view and call
`assertNoneMissed(root)`. It works like this:

```
end of render      store two hashes per visible widget:
                     layout inputs (Size, Anchor, padding, caption, ...)
                     paint inputs  (colors, icon, checked, ...)
start of Phase 3   after the updateView() calls, hash again:
                     paint hash differs, not dirty        -> error
                     layout hash differs, no layout dirty -> error
                   report widget name, uId and field group
```

- It must run on every loop step, even when nothing is dirty, because that is
  exactly the failing case.
- Exclude `rect`, dirty flags and the caches inside `TextLabel`.
- State read by `CustomDraw` delegates and state kept by systems and models
  (text edit, press, hover) is not covered.
- A caption on a fixed-size widget counts as a paint input only.
- It must compare before `preLayout`, since systems may adjust fields there.
  `TooltipSystem` sets `maxWidth` and `maxHeight` this way.

This gives setter-like safety without a second way to change widgets.

## 2. How the binding was supposed to work

```d
b.bindText(() => m.exportTitle)
 .bindEnabled(() => m.hasVideo);
```

The snippet left out who runs the lambdas. **It is a pull design: nothing
subscribes to a field, and the model does not know about the binding.**

1. `() => m.exportTitle` is a getter. It captures the model *reference*, so it
   reads the current value whenever it is called, not the value at build time.
2. `build()` creates the widget and adds a small sync function to a list owned
   by the view.
3. When the view's tracker reports a new version, the view runs the whole list.
4. Each entry calls its getter, compares with the widget field, and on a
   difference assigns it and calls `update()` with the matching scope.

```
controller: edit() / commit()      version 7 -> 8
     |
Phase 2a: Controller.update()      tracker sees 8, returns Effects.view
     |
Phase 3:  View.update()            bindings.syncAll()
     |                               getter -> compare -> assign -> update()
layout / render
```

*Proposed core (simplified):*

```d
struct ViewBindings {
  void add(void delegate() sync) {
    assert(sync !is null);
    fSyncs ~= sync;
  }

  void syncAll() {
    foreach (sync; fSyncs) {
      sync();
    }
  }

private:
  void delegate()[] fSyncs;
}

// what bindText(getText) registers for widget `w`:
bindings.add(() {
  if (assignIfChanged(w.components.textLabel.caption, getText())) {
    w.update(WidgetUpdateScope.content);
  }
});
```

"Re-evaluated on model commit" was loose wording. Evaluation happens in the
next `View.update()`, so several commits before it cause one evaluation.

| Gain                                | Cost                               |
|-------------------------------------|------------------------------------|
| Creation and sync sit together      | A second way to update widgets     |
| Fewer widget fields kept in views   | One delegate per bound property    |
| A new widget cannot miss its sync   | Harder to step through in debugger |
| Could later back a text UI format   | Getters that format text allocate  |
|                                     | on every sync, even if unchanged   |

Two practical traps: lambdas made in a loop can share the loop variable, and
bindings of a released widget must be removed.

**Recommendation: do not add bindings now.** They are not the per-field
callbacks you want to avoid, but they are still a collection of delegates and a
second update path. Explicit `syncXxx(model)` functions with `assignIfChanged`
cover the need. Reconsider if you build the text format from `TODO.md`: a file
needs some way to say "this caption comes from that model value".

## 3. What "keyed child lists" means

It concerns how child widgets are matched to data items when a list changes.

**By index (today).** `WidgetArrayComponent` makes child `i` show item `i`.
Suppose C has focus and X is inserted at the front:

```
items before:  A   B   C          items after:  X   A   B   C
widgets:       w0  w1  w2*        widgets:      w0  w1  w2* w3
                       focus                            shows B now
```

All widgets are rebound, and focus stays on `w2`, which now shows B. The same
happens to anything stored in the widget: a press animation, a text draft or a
scroll position.

**By key.** Each item has a stable id, and the container remembers which widget
belongs to which id:

```
items after:   X   A   B   C
widgets:       w3  w0  w1  w2*    only w3 is new; focus stays with C
```

*Proposed algorithm:*

```
for each item, in order:
  widget = widgetFromKey[item.key], or create one
  move it to this position
  rebind it if the item changed
release or pool the widgets whose key is gone
```

This is what `key` does in React and Flutter, and `id` in SwiftUI's `ForEach`.
`VirtList` solves part of it differently: the model records `insertItems` and
`removeItems`, so the list knows how indices shifted.

It would need a key method on the provider and a `Widget.moveChild(from, to)`.
Today `addChild` only appends, and child order is also layout and z-order.

**Recommendation: defer.** It pays off when items are inserted, removed or
reordered *and* rows hold live state, such as closable tabs or an export queue
with editable rows. Fixed tabs and an append-only log do not need it.

## 4. `Behavior` objects

The checkbox parts of this section describe the old, single-widget checkbox. It
has since been rebuilt as a widget tree with a `WidgetView` + controller pair
instead of a `Behavior` (see `composite-widget.md`). `TabControl` stayed such a
pair too and now takes its models through `ViewArguments`, so no `Behavior`
trial is planned.

### 4.1 The problem

One control's logic is spread over several places. For the checkbox:

| Part                             | Where                               |
|----------------------------------|-------------------------------------|
| State, colors                    | `widgets/checkbox_comp.d`           |
| Mouse, keys, command sync        | `widgets/internal/checkbox_system.d`|
| Drawing                          | `drawCheckbox` in `widget_painter.d`|
| Content size                     | `layout_content_size.d`             |
| Built-in field                   | `WidgetComponents`                  |
| Construction                     | `controls/checkbox.d`               |

`CheckboxSystem` and `ButtonSystem` each implement press tracking and
activation keys, and each scans all visible widgets to find its own.

Composite controls add another layer. `TabControl` keeps per-instance state in
`TabControlEntry`, found through an `Entry[Widget]` map in a global view. That
view is found by string name and needs registration at startup. The file has
about 1,550 lines before its tests.

### 4.2 The idea

A widget may own one object that holds its state and handles its events:

```d
/// Proposed. Per-widget logic; all hooks run on the main thread.
abstract class Behavior {
  /// The widget became live; `w` and `host` stay valid until onDetach.
  void onAttach(Widget w, WidgetSystemHost host) {}
  /// The widget is being released: stop timers, drop references.
  void onDetach() {}
  /// An event routed to this widget. Returns true to consume it.
  bool handleEvent(in AppEvent event) { return false; }
  /// Pull models: check trackers, assign fields, call Widget.update().
  void update() {}
  /// Draw the contents, in place of the painter's per-control branches.
  void paint(Renderer r, in RectF content) {}
}
```

| Hook          | Called when                          | Replaces              |
|---------------|--------------------------------------|-----------------------|
| `onAttach`    | `build()` finishes                   | view registration     |
| `onDetach`    | `releaseWidget`                      | release purges        |
| `handleEvent` | pointer hits it, or it has focus     | scans in each system  |
| `update`      | once per loop step, before layout    | `syncStates` loops    |
| `paint`       | the painter reaches the widget       | painter `if` chain    |

One new `BehaviorSystem : WidgetSystem` calls the hooks, so the pipeline stays:

```
key event     -> capture pass -> behavior of the focused widget
pointer event -> bubble pass  -> behavior of the topmost hit widget
                                 (a pressed widget keeps it until release)
after updateView() calls      -> update() of all attached behaviors
render        -> painter      -> background, behavior.paint(), border
```

The sync point matters. App views commit control models inside `updateView()`
(for example `updateTextEditText`), so behaviors should pull *after* those
calls and before the dirty check in `runPhase3Render`. That is a new step.

It follows your rule from section 1: behaviors pull versions, assign, call
`update()` and send events. They store no callbacks.

### 4.3 Example: checkbox

Shared press logic is written once:

```d
/// Proposed. Mouse press/release and Enter/Space activation.
abstract class PressBehavior : Behavior {
  override void onAttach(Widget w, WidgetSystemHost host) {
    fWidget = w;
    fHost = host;
  }

  override bool handleEvent(in AppEvent event) {
    // Tracks press, drag-off and release; calls setPressed() and, on a
    // completed click or key press, activate().
    return handlePress(event);
  }

protected:
  /// The control was clicked or activated from the keyboard.
  abstract void activate();

  Widget fWidget;
  WidgetSystemHost fHost;
  bool fPressed;
  // handlePress() and setPressed() omitted
}
```

The checkbox adds only what is specific to it:

```d
/// Proposed.
final class CheckboxBehavior : PressBehavior {
  CheckboxStyle style;
  bool checked;
  EventId actionEvent;
  Nullable!(ModelTracker!CommandStateModel) commandTracker;
  EventId command;

  override void update() {
    if (commandTracker.isNull || !commandTracker.get.update()) {
      return;
    }
    const model = commandTracker.get.getModel();
    bool changed = assignIfChanged(checked, model.getChecked(command));
    changed |= assignIfChanged(
      fWidget.inputEnabled, model.getEnabled(command)
    );
    if (changed) {
      fWidget.update(WidgetUpdateScope.visuals);
    }
  }

  override void paint(Renderer r, in RectF content) {
    // Body of today's drawCheckbox, reading `checked`, `fPressed`, `style`.
  }

protected:
  override void activate() {
    // Fires `command`, or sends `actionEvent` through passViewEvent.
  }
}
```

The app side does not change: it receives `actionEvent` in its controller,
commits the model, and its view assigns `checked` and calls `update()`.

### 4.4 Example: what `TabControl` would lose

- `TabControlEntry` becomes the fields of `TabControlBehavior`.
- `findEntry`, `entryField` and `findOwningView` are not needed: the object
  handling the event is the instance.
- No string name, and no tab entry in `registerStandardControls`.
- Release cleanup is `onDetach`, not a purge of a global map.

Scrolling, arrow state and "reveal the active tab" stay, so this removes
plumbing rather than most of the file.

### 4.5 Limits and costs

- **Keep `WidgetSystem` for work across widgets**: layout, focus, hit-testing,
  tooltips, dialogs, video. A behavior should touch only its own subtree.
- **One behavior per widget.** Combine through child widgets or a shared base
  class. A list of behaviors would bring back ordering questions.
- **Content size** needs a `measure` hook too, or the checkbox branch in
  `calcContentSize` stays.
- **It contradicts a current rule.** `codestyle.md` section 5 says per-widget
  behavior uses `WidgetComponent` + `WidgetSystem`. Change that text, and the
  matching one in `AGENTS.md`, only if the trial succeeds.
- During migration both styles exist side by side.

**Recommendation:** convert `Checkbox` only, then compare size and test effort.
Continue with `TabControl` if it is clearly simpler. This also answers the
`TODO.md` question on whether `Button` and `Checkbox` should be components.

## 5. Make the sink a paint offset

**Done**, in `StateLook` instead of `ButtonComponent`, which no longer exists.
The text below describes the state before.

**Today.** A pressed button's caption moves down by up to `sinkPx` (2 px).
`ButtonComponent.applySink` does this by growing the top padding, shrinking the
bottom padding and calling `update(WidgetUpdateScope.layout)`.

`layout` marks every ancestor, so the whole visible tree is laid out again. The
sink moves in whole pixels (0, 1, 2, 1, 0), so one full click causes up to four
layouts. No widget changes size or position: the two padding changes cancel.
Scrollbar arrows use the same function.

**Proposed.** Keep padding constant and shift only what is drawn:

```d
// Widget: drawing offset of the contents; ignored by layout and hit tests.
PointF contentOffset = PointF(0, 0);

// ButtonComponent.applySink, after the "unchanged" check:
w.contentOffset = PointF(0, effectiveSink);
w.update(WidgetUpdateScope.visuals);

// WidgetPainterSystem.drawWidget:
const RectF absContentRect = RectF(
  absRect.x + contentArea.x + w.contentOffset.x,
  absRect.y + contentArea.y + w.contentOffset.y,
  contentArea.width,
  contentArea.height
);
```

- The picture is the same, because the padding change already moved the content
  rect without resizing it. The content clip moves along, as it does now.
- Keep the clamp to the bottom padding, so the caption stays inside the border.
- `basePadding` is then unnecessary, as is restoring padding in `resetPress`.
- Tests that check padding after a press must check `contentOffset` instead.

The general rule: **an animation should change only paint properties** (offset,
color, opacity) unless other widgets really must move. CSS `transform` and
Flutter's `Transform` exist for the same reason.

## 6. Shared frame clock

**Done** in `yguilib.internal.frame_clock`, for controllers and widget systems,
with these differences from the proposal below:

- `requestFrame` takes a `maxFps`; `displayFps` means no limit.
- The first frame of an animation gets one frame interval as `dtSec`, not 0.
- A swap that should wait for vsync but returns at once is detected, and the
  timed wait is used until the animations end.
- While the window is hidden, frames run at 10 per second, so animations end.
- Slow or long-running changes stay on timers: the busy spinner (now 50 ms
  instead of 16) and the caret blink.

The text below describes the state before.

**Today.** Each animation owns a repeating timer of `TimerIntervalMs.fps60`,
which is 16 ms: button presses, tooltip fades and guidemo hover buttons. The
app's busy spinner uses its own 16 ms constant.

- 16 ms is 62.5 Hz. On a 60 Hz display it slowly drifts against the refresh, so
  a frame is sometimes skipped. On 144 Hz animations still step at 62.5 Hz.
- Timers started at different moments have different phases. Two animations can
  wake the loop twice per interval and render the window twice.
- Every animated system repeats the start, stop and "am I idle" code.
- The C wrapper never sets a swap interval, so vsync is left to the default.

**Proposed.** Ask for the next frame instead of owning a timer:

```d
struct FrameTime {
  long nowNs;   /// Same value for everything animated in this frame.
  float dtSec;  /// Since the previous frame, clamped; 0 for the first.
}

// WidgetSystemHost
/// Calls `target.onFrame` once, before the next render. Request again from
/// onFrame to continue. Repeated requests for one frame are merged.
void requestFrame(WidgetSystem target);
```

```d
override void onFrame(ref WidgetSystemContext ctx, in FrameTime t) {
  stepAnimations(t.dtSec);
  if (!anim.empty) {
    host.requestFrame(this);   // otherwise the loop goes back to sleep
  }
}
```

Controllers need the same call, for example for the busy spinner.

```
frames requested?  no  -> wait for an event or timer, as today
                   yes -> drain input
                          Phase 2a  model sync
                          Phase 2b  timers, then onFrame for all requesters
                          Phase 3   views, layout, render
                          swap      waits for the display when vsync is on
```

All animations share one timestamp and one render, and speed follows the
display. Idle CPU stays at zero, because a request lasts one frame.

Details that need care:

- **No swap means no waiting.** If `onFrame` dirties nothing, nothing is
  rendered and the loop would spin. In that case wait until the next expected
  frame time, taken from the display refresh rate.
- **Hidden windows.** Swap may block or return at once depending on platform.
  Do not run frames while minimized; let animations jump to their end.
- **Set the swap interval explicitly** through the SDL wrapper, and handle it
  failing by using the same timed wait.
- **Keep `TimerService`** for real time: tooltip delay, key repeat, caret blink
  and video deadlines from `MediaClock`.
- **Tests** can supply the time, as `TimerService.setClock` already allows.

An `animateTo(...)` helper could follow, but the clock is the useful part.
`AnimationTimer` already covers progress and direction.

## 7. Layout boundaries and rect batching

### 7.1 Layout boundaries

**Today.** `markLayoutDirty` marks all ancestors up to the root. If anything is
marked, `LayoutSystem` processes every visible widget. Text measurement is
cached, which removes the most expensive part, but the passes still run.

The clearest case is playback. The timecode button used `autoWidth()`, so a new
caption meant a layout of the whole tree, although its width rarely changed. It
now has a fixed width. The thumb of the timeline scrollbar also needed a layout
per frame, as it moves through its `Anchor`. It is now shown at whole logical
pixels unless dragged. Layouts in 4 s of playback at 25 fps:

| Video  | Before | After |
|--------|--------|-------|
| 10 min | 100    | 8     |
| 20 s   | 100    | 100   |

In a short video the thumb still moves by more than a pixel per frame.

There are two independent ways to stop early.

**A. Stop when the size did not change.** Measure the changed widget first. If
its outer size is the same as before, its parent cannot be affected:

```
caption changed -> measure the timecode button
                     same size  -> done, repaint only
                     new size   -> lay out the parent, repeat the check there
```

This handles the timecode, counters and most label changes. "Needs measuring"
must then climb during layout, not at the moment of marking.

**B. Stop at a boundary.** If a widget's size does not depend on its contents,
changes inside it cannot affect anything outside:

```
root
 |- content
 |   `- info strip ...
 `- dialog layer
     `- card, fixed 480x320       <- boundary
         `- label, auto size      <- changed: lay out only the card subtree
```

A safe first definition is `fixed` width *and* `fixed` height. Widgets whose
size comes only from their parent (`fraction`, or anchored on all four sides)
can be added later with tests.

```d
// When climbing from a changed widget (proposed):
//   the changed widget itself never stops the climb: its own size, margin or
//   visibility may have changed, and the parent must see that
//   an ancestor that is a boundary is marked, and the climb stops there
//   above it, set only subtreeLayoutDirty so the pass can find it
```

`visibleWidgets` is in pre-order, so a subtree is one continuous slice. Storing
its end index lets the existing two passes run on that slice alone.

Risks to test: wrapped text and wrapping flex rows, where width decides height;
`sizeToLargest` switchers, which measure hidden pages; hidden subtrees keeping
stale flags. A useful test lays out random trees both ways and compares rects.

**Measured** (release build, offscreen, 1280x720, 25 fps video, CPU time):

| Playback | Layouts/s | One layout | Renders/s | One render |
|----------|-----------|------------|-----------|------------|
| 12 min   | 1-2       | 0.04 ms    | 52        | 0.4 ms     |
| 10 s     | 26        | 0.03 ms    | 52        | 0.4 ms     |

Even in the short video layouts take about 0.8 ms of each second, and renders
about 21 ms. None of these layouts changed a rect: the scrollbar controller had
already set the rect of the thumb. In guidemo a layout of up to 140 widgets
takes 0.02-0.3 ms, mostly when a page is opened. Renders have since dropped to
27 per second, see 7.2.

**Recommendation:** the stable timecode width and the whole-pixel thumb are
done. Neither A nor B is worth its risk for speed now; return to them if a
much larger widget tree shows layout in these numbers. A as described would not
help the thumb either, since the change is its anchor, not its size.

### 7.2 Rect batching

**Today.** `TextBatch` joins consecutive text draws. Every rect, rounded rect
and border first flushes that batch, then sets its uniforms, uploads its
vertices and makes its own draw call. A row of buttons therefore gives:

```
bg, text, border, bg, text, border, ...   = one draw call for each item
```

**Batching rects alone would not help much**, since text sits between them and
the order must be kept for correct overlap. Two changes are needed together.

**A. One pipeline for rects and glyphs.** Move the per-shape uniforms into
vertex attributes and add a `kind`:

```d
struct UiVertex {            // proposed
  float x, y;                // position
  float u, v;                // glyph UV, or position from the rect center
  float halfW, halfH;        // rounded rect
  float radius, lineWidth;   // lineWidth 0 fills
  ubyte[4] color;
  float kind;                // 0 plain rect, 1 rounded rect, 2 glyph
}
```

The fragment shader picks the distance function or the atlas by `kind`. Shapes
stay in paint order in one buffer. Dashed borders can keep their own pipeline.

**B. Stop clipping from breaking batches.** `clipContents` is true by default,
so the painter sets a scissor around each widget's contents, and a scissor
change flushes. Either:

- skip the clip when the laid-out text fits inside the content rect, which is
  the usual case and a small change, or
- put the clip rect in the vertex data and test it in the shader.

A batch then ends only for a real clip change, a texture other than the atlas,
video, `Canvas`/`CustomDraw`, or a full buffer.

Risks: plain rects now have hard edges, so they need their own `kind` to stay
crisp; the larger vertex costs upload size; pixel tests need rechecking.

**Measured** with the counters of `yguilib.internal.frame_stats`. They are shown
by the debug draw overlay (Alt+F12, debug builds) and logged once per second
with `SDL_LOGGING=app=trace`:

| Per frame            | Draw calls | Of these text | Clip changes |
|----------------------|------------|---------------|--------------|
| yvidtrim, playback   | 152        | 5             | 88           |
| yvidtrim, options    | 198        | 17            | 146          |
| guidemo, by page     | 41-207     | 10-51         | 51-294       |

The options row is the maximum for draw calls and the average for the others.
Rendering takes 0.3-0.7 ms of CPU time on average. GPU time was not measured.

Where the draw calls of the yvidtrim main window come from (paused, 150 in all):

| Source                                | Draw calls |
|---------------------------------------|------------|
| Icons (vector paths, 1-3 per path)    | 84         |
| Rounded rects (button fill, border)   | 49         |
| Plain rects and borders               | 11         |
| Text                                  | 5          |
| Video                                 | 1          |

So text is not the problem: B would save at most a few of 152 draw calls there,
and at most a quarter to a third on most guidemo pages. A would remove the
rounded rects, but not the icons. Drawing icons as textures from the glyph
atlas would save more than either.

The larger saving was elsewhere: playback rendered **twice per video frame**.
`VideoSystem` announced a frame while rendering it; the controller then moved
the timecode and the thumb, which needed a second render. It now announces the
frame when it takes it from the queue and shows it after the controller has
reacted: 27 renders per second at 25 fps instead of 52.

**Recommendation:** one render per video frame is done. Next icons in the
atlas, if weak GPUs matter. B and A only for dense lists.

## 8. Other points from the review

### 8.1 Accessibility

There are no roles, accessible names or screen reader bridge. Add a semantics
component (role, label, value, state, actions) that built-in controls fill in,
then expose it through a library such as AccessKit, which has a C API and suits
the private-wrapper rule. The same data gives tests stable selectors.

### 8.2 Theming

Done. `style.d` used to hold literal colors that were copied into components at
build time, so a live switch was not possible. Now both apps switch between a
dark, a light and a high-contrast light theme while running.

- Colors are named by purpose (`ColorRole`: `surface`, `accent`, `textMuted`,
  `danger`, ...). `style.d` holds one palette per theme.
- `UiSystem.getTheme()` is a `ThemeModel : VersionedModel` with the current
  theme.
- Components store a `ThemeColor`: a role, or a pair of literal colors (dark,
  light; the light one serves both light themes). The painter looks it up in the
  current palette. The first idea was that views pull
  the model and assign their colors again; with references no view takes part,
  and recycled list rows, closed menus and hidden pages cannot keep old colors.
- A switch is one repaint without layout.
- A plain `ColorF` is still accepted and looks the same in all themes.
- `ButtonStyle` has colors by state: normal, hover, pressed, checked, disabled
  (`StateLook`), and optionally focused (`ButtonStyle.focused`, shown while
  the focus ring is).

### 8.3 Built-in controls bypass the extension API

`WidgetComponents` has 31 built-in fields. `WidgetPainterSystem` no longer has
branches for single controls: the checkbox, menu check mark and combobox arrow
are child widgets with an `IconComponent`. It draws generic components
(background, video surface, icon or text, text edit, border), and user code
draws through `CustomDraw`.

### 8.4 Text

- Done: the caret, selection and deletion move by grapheme, so emoji and
  combining characters stay whole. Label wrapping and ellipsis do the same.
- Done: characters missing in the current font come from system fonts, found
  with fontconfig (`Renderer.setFallbackFinder`). Color emoji are not
  supported, and scripts such as Arabic need an SDL3_ttf with HarfBuzz.
- Text direction is not exposed, and caret movement assumes left-to-right.
  Right-to-left text needs testing.
- Multi-line editing is missing (already in `TODO.md`).

### 8.5 Windows

`UiSystem` has one main window. Menus, tooltips and dialogs cannot extend past
it. `WidgetSystemContext` already carries a window, but the pipeline caches one
set of visible widgets. Leave this until an app needs it.

### 8.6 Partial repaint

One dirty widget repaints the whole window. That is normal for GPU interfaces
and simple to reason about. Change it only if profiling shows a need.

### 8.7 What works well and should stay

- Capture, then controllers, then bubble event order
- Main-thread UI, with other threads going through `sendAppEvent`
- Pull-based models with versions
- No timers and no CPU use when idle
- Commands with input contexts and user key bindings
- Virtualized lists and headless tests

## 9. Suggested order

1. Done: `assignIfChanged`, the shared `updateCaption`, `updateVisibility` and
   `updateInputEnabled`, and the missed-`update()` checker
2. Done: sink as a paint offset; stable timecode width
3. Done: theme model with a dark and two light themes; hover colors
4. Done without `Behavior`: `Checkbox` and `TabControl` are composites
5. Done: shared frame clock
6. Grapheme-aware editing and font fallback are done; next semantics
7. Draw-call and layout measurements (7.1, 7.2) and one render per video frame
   are done; next icons in the atlas if needed
8. Keyed lists, bindings and multiple windows only when a feature needs them

Steps 1 and 2 are small and independent. Decide step 4 before designing the
text format for widget trees, because the format depends on how a control is
defined.
