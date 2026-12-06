# Phase 06: Unify `TextEdit`/`TextInput`, `WidgetBuilder` & Control Registration

Part of [yguilib-simplify.md](yguilib-simplify.md).

## Goals
Eliminate `TextEditBuilder`/`TextInputBuilder` duplication, simplify
`WidgetBuilder`'s component setters, and remove control event/registration
boilerplate across apps and tests.

## Tasks

### 1. Unify `controls/text_edit.d` & `controls/text_input.d`
- Move clipboard shortcut handling (`Ctrl+C/V/X`, `Shift+Ins/Del`) from
  `controls/text_input.d` + `widget/internal/text_input_key_system.d` directly
  into `widget/internal/text_edit_system.d` (using `WidgetSystemHost`'s
  clipboard methods, which `UiSystem` implements).
- Delete `yguilib/source/yguilib/widget/internal/text_input_key_system.d` and
  remove its registration from `internal/uisystem_impl.d`.
- Merge `TextEditBuilder` (`controls/text_edit.d`) into `TextInputBuilder`
  (`controls/text_input.d`):
  - Add `.contextMenu(bool enabled)` to `TextInputBuilder` (controlling
    whether the right-click Cut/Copy/Paste `PopupMenu` wiring is attached).
  - Delete `yguilib/source/yguilib/controls/text_edit.d` and update
    `yguilib/meson.build`.
- Migrate `source/yvidtrim/uitree/overlays.d` and `source/guidemo/` callers
  from `TextEditBuilder` to `TextInputBuilder` (giving `yvidtrim` overlays
  clipboard shortcuts automatically).

### 2. Simplify `WidgetBuilder` Component Setters
- `yguilib/source/yguilib/widget/builder.d`:
  - Update `component(C : WidgetComponent)(C comp)` (L922) to dispatch via
    `static if (isBuiltinComponent!C)` (writing the corresponding built-in
    field on `WidgetComponents`) and fall back to `components.set(comp)` for
    user custom components.
  - Remove the 9 redundant `*Component` setters (`sizeComponent`,
    `anchorComponent`, `virtListComponent`, `dialogLayerComponent`,
    `popupMenuLayerComponent`, `switcherComponent`, `tooltipLayerComponent`,
    `tooltipComponent`, `textEditComponent`) and update call sites to
    `.component(...)`.

### 3. Consolidate Control Event & Standard Registration Boilerplate
- Inline the 8 three-line `registerXxxEvents` wrappers (`dialog.d`,
  `popup_menu.d`, `scrollable_textbox.d`, `scrollbars.d`, `tabcontrol.d`,
  `text_input.d`, `ui_layers.d`, `virtlist.d`) directly into
  `controls/internal/control_events.d` (`registry.registerSet!...`).
- Add a public `registerStandardControls(UiSystem ui)` helper (e.g. in
  `controls/ui_layers.d` or a dedicated `controls/register.d`) that registers
  and pushes the standard control controllers (`Scrollbars`,
  `ScrollableTextBox`, `TabControl`, `TextInput`, `VirtList`).
- Migrate `source/yvidtrim/app.d`, `source/guidemo/guidemoapp.d`, and test
  setup helpers (`source/yvidtrim/controller.d`, `source/yvidtrim/view.d`) to
  use `registerStandardControls(ui)`.
- Remove the internal import `yguilib.widget.internal.scroll_textbox_key_system`
  from `source/yvidtrim/controller.d:1693` unittest (use public `UiSystem` /
  `makeHeadlessUiSystem()` setup instead).

## Verification
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
