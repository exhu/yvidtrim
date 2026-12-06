# update-broadcast phase 1: broadcast semantics and API

Overview: [update-broadcast.md](update-broadcast.md)

## Steps
1. `yguilib/source/yguilib/events/package.d`: `makeNoRepeatUpdate()` takes
   no argument; remove `UpdateData.target` (drop `UpdateData` if empty and
   adjust `payload`/`updateData` accordingly).
2. `yguilib/source/yguilib/internal/uisystem_impl.d`:
   - `drainMessageBus`: an `update` event sets `batch.requestUpdateAll`
     (rename the flag to `updateRequested`); remove the popped-controller
     drop branch.
   - `dispatchToControllers`: `effects.update` sets the batch flag instead
     of `lists.updateRequested.addUnique(c)`; remove
     `EventStepLists.updateRequested`.
   - `runPhase2Updates`: if the flag is set, call `update()` on every
     active controller (newest to oldest), then `runUpdatePhase`.
   - `onTimer` returning `Effects.update`: keep sending
     `makeNoRepeatUpdate()` (now broadcast, next step).
3. `yguilib/source/yguilib/controller/package.d`: `requestUpdate()` sends
   the broadcast; delete `requestUpdateAll()`; update doc comments on
   `Effects.update`, `Controller.update`, `onTimer`.
4. Migrate call sites (use `search-code`):
   - all `requestUpdateAll()` -> `requestUpdate()` (guidemo pages,
     `source/guidemo/controller.d`, `virtlist.d` test, controller test);
   - `makeNoRepeatUpdate(controller)` in `controls/text_input.d` and
     `controls/scrollable_textbox.d` (key system) -> no argument.
5. Tests in `uisystem_impl.d` (the "targeted update()" unittest near the
   `TargetCtrl` class): rewrite to assert broadcast: one controller's
   `requestUpdate()` / `Effects.update` from `handleEvent` / timer
   `Effects.update` runs `update()` on all active controllers once per
   step; `updateView()` only for controllers that requested `view`;
   `update()` returning `Effects.update` still asserts. Remove the
   popped-controller drop case.
6. Keep the scrollbar workaround code compiling (only adjust
   `makeNoRepeatUpdate` calls); it is removed in phase 2.

## Check
- No `requestUpdateAll` or `updateData.target` left in sources.
- `WidgetViewControllerBase.update()` returns `Effects.withView()`; confirm
  each `WidgetView.update()` returns false when its models are unchanged,
  so a broadcast does not force a render every step (fix any that don't).
- `run_verify.d --checks` passes.
