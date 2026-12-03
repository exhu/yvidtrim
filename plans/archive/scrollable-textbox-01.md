# Phase 1: Reusable `ScrollableTextBox` Control in `yguilib`

## Scope
Create `yguilib/source/yguilib/controls/scrollable_textbox.d` implementing a
Tier-2 composite control (`Model` + `Style` + `Registration` + `Builder` +
`WidgetView` + `WidgetViewController` + `registerScrollableTextBox`) and add
it to `yguilib/meson.build`.

## Widget Tree
```text
<rootName>  (flexRow, gap=scrollbarGap, justify=start, alignItems=stretch)
            [viewEvents: scrollableTextBoxAreaChangedEvent,
             viewName: ScrollableTextBoxWidgetView]
+-- <rootName>ScrollArea  (fractionWidth=1, minWidth=1, fractionHeight=1,
|   |                      minHeight=1, padding=viewportPadding, roundBg,
|   |                      border, ScrollableArea, onScrollChanged)
|   +-- <rootName>TextLabel  (fixedWidth synced to viewportSize.x, autoHeight,
|                             multiline=true, ellipsis=false)
+-- <rootName>VScroll  (ScrollbarBuilder, FlexDirection.column,
                        fixedWidth=scrollbarThickness, fractionHeight=1,
                        minHeight=1, event=scrollableTextBoxScrollEvent)
```

## Files
1. `yguilib/source/yguilib/controls/scrollable_textbox.d` (NEW)
   - `ScrollableTextBoxModel : VersionedModel`: `text`, `scrollOffsetY`,
     `contentHeight`, `viewportHeight`, `withText(string)`,
     `requestScrollToTop()`, `requestScrollToBottom()`,
     `requestScrollOffset(float)`.
   - `ScrollableTextBoxStyle`, `ScrollableTextBoxRegistration`,
     `ScrollableTextBoxBuilder`.
   - `ScrollableTextBoxWidgetView : WidgetViewBase`:
     - Auto-syncs `textLabel` wrap width to `max(1.0f, viewportSize.x)` in
       `handleScrollChanged`.
     - Syncs internal `ScrollbarModel` and `ScrollableTextBoxModel` metrics.
     - Scroll operations (`applyScrollbarOffset`, `scrollBy`, `scrollByLines`,
       `scrollByPages`, `scrollToTop`, `scrollToBottom`, `scrollByWheel`).
     - Hit-test (`findHitWidget`) with z-order occlusion check and keyboard
       target lookup (`findKeyboardTarget`) respecting visibility,
       `inputEnabled`, `keyboardScrollEnabled`, and last clicked box.
   - `ScrollableTextBoxWidgetViewController : WidgetViewControllerBase`:
     - Handles `scrollableTextBoxAreaChangedEvent` and
       `scrollableTextBoxScrollEvent`.
     - `mouseButtonDown`: non-consuming click activation.
     - `mouseWheel`: scrolls hovered visible enabled box vertically.
     - `keyDown`: `j`/`Down`, `k`/`Up`, `PageDown`/`PageUp` (including
       repeat, no modifiers) and `Ctrl+Home`/`Ctrl+End`.
   - `registerScrollableTextBox(UiSystem ui)`.
   - Headless `unittest` blocks covering tree construction, `verifyAllNamed`,
     wrap-width auto-sync, scrollbar sync, all keyboard shortcuts, mouse
     wheel (inside/outside/occluded/hidden/disabled), and model mutations.
2. `yguilib/meson.build` (MODIFY)
   - Add `'source/yguilib/controls/scrollable_textbox.d'` to `yguilib_src`.

## Verification
```bash
rdmd .agents/skills/gui-widget/scripts/gui_widget.d --audit
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
