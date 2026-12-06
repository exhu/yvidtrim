# update-broadcast phase 2: remove scrollbar sync workarounds

Overview: [update-broadcast.md](update-broadcast.md)
Requires phase 1 (broadcast `update()`).

## Steps
1. `yguilib/source/yguilib/controls/scrollable_textbox.d`:
   - remove `fScrollbarDirty`, `takeScrollbarDirty()`,
     `syncScrollbarIfNeeded()`, `requestScrollbarUpdate()` and the
     `ScrollableTextBoxWidgetViewController.updateView` override;
   - remove the `syncScrollbarIfNeeded(stbv)` calls in
     `handleAreaChangedEvent`, `handleMouseWheelViewEvent`,
     `dispatchScrollKey`;
   - make `syncScrollbarMetrics` `static` again.
2. Rewrite the unittest "Keyboard scrolling (`j`/`k`) schedules an update
   for `ScrollbarWidgetViewController`" to be behavioural: run real event
   loop steps (or `update()` + `updateView()` on all controllers as the
   loop would) after `j`/`k` and assert the thumb `rect.y` moves down/up.
   Drop the `hasSbUpdate()` / `updateData.target` checks.
3. `source/yvidtrim/controller.d`: remove `requestScrollbarUpdate()` and
   its call after `fScrollbarTracker.commit(edit)`; make sure the
   enclosing path already yields `Effects.update` (or calls
   `requestUpdate()`) so the scrollbar controller pulls the new model.
4. Search for other cross-controller wakeups (`findByName(` +
   `requestUpdate`/`makeNoRepeatUpdate`) and remove them the same way.

## Check
- `run_verify.d --checks` passes.
- Smoke test: `run_verify.d --run yvidtrim`, open help dialog, scroll with
  `j`/`k`, PageUp/PageDown, wheel, Ctrl+Home/End: scrollbar thumb follows
  in the same frame. Timeline scrollbar follows playback.
