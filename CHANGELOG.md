# Changelog

All notable changes to this project will be documented in this file.

The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.30.0] - 2026-12-27

### Added

- `yguilib` `ModelStore`, `ModelHandle!T`, and `ModelReader!T` for reactive
  model tracking with bounded dirty convergence and selective wakeup of
  subscribed controllers, widget systems, and views.
- `yguilib` `WindowMetricsModel` and `EventLoop` extracted from
  `UiSystemImpl`.
- `yguilib` `preLayout` and no-op update telemetry counters in `FrameStats`.
- `yguilib` architecture overview doc
  (`documentation/yguilib-architecture-overview.md`).

### Changed

- Simplified the `yguilib` `UiSystem` event loop and update pipeline with
  `LoopStep`, symmetric sync, uniform quit handling, system-only update
  wakeups, and debug guards against mutating registered models during
  presentation.
- Collapsed the `Controller` contract (`onModelsChanged()`, void-returning
  `updateView()` and `WidgetView.update()`) and retired `ModelTracker`,
  `Effects`, and `HandleResult`.
- Migrated `yguilib` widget systems, composite controls, utils, `guidemo`,
  `helloworld`, and `yvidtrim` to `ModelStore`, `ModelHandle`/`ModelReader`,
  and `WindowMetricsModel`.

### Fixed

- `yguilib` assert on quit from using disposed models after the main loop.
- `yguilib` endless recursion when dumping widgets that hold store models
  (marked `ModelStore` back-links as `@SerIgnore`).
- `guidemo` startup log now dumps only the simple widget tree instead of the
  full (~28 MB) tree.

## [0.29.0] - 2026-12-26

### Added

- `.mkv` and `.mov` output containers in the `yvidtrim` Options Encode tab.
- Optional video and audio codec selection in the `yvidtrim` Options Encode
  tab, with codecs constrained to the chosen container (`x264`, `x265`, `vp9`,
  `av1`, `prores`; `aac`, `opus`, `pcm`, `flac`), CRF quality control, ProRes
  profile selection (`lt`, `proxy`, `standard`), and audio bitrate selection.
- `yguilib.common.formatByteSize` helper using IEC binary units.

### Changed

- `yvidtrim` uses any non-empty configured output directory for the current
  session; the "always use output dir" checkbox now controls whether it is
  persisted and loaded across launches (CLI `-d` still overrides).

## [0.28.0] - 2026-12-26

### Changed

- The `yguilib` dialog header Close button uses red danger styling
  (`DialogStyle.closeButtonColors`, `closeButtonPressed`,
  `closeButtonStyle()`) and symmetric padding so its X icon visibly sinks on
  press.

### Fixed

- `yguilib` refreshes the cached unclipped widget list after layout, so widgets
  created during `SystemPhase.layout` are immediately visible to `postLayout`
  and subsequent visuals-only passes.

## [0.27.0] - 2026-12-26

### Added

- `Alt` shortcuts in dialogs: hold `Alt` to underline a letter of each control,
  then press the letter to press a button, toggle a checkbox or focus a field.
  They work in the Jump, Options, UI scale and Export dialogs.
- `yguilib` access keys: `ButtonBuilder.accessKey`, `CheckboxBuilder.accessKey`
  and the `AccessKey` component for field labels. If several controls of a
  dialog share a key, it moves the focus between them. Message boxes and the
  guidemo dialogs page use them.
- `yguilib` file dialogs, `FileDialogBuilder` and `showFileDialog`: open a
  file, save a file or select a directory. They have file type filters and
  icons, a sidebar with places, hidden files, sorting, keyboard control, an
  optional New folder button and an optional preview pane made by the
  application. Directories are read in the background. The new guidemo page 18
  shows them.
- `yguilib` `KeyEvents.typed` (an event for typed characters), the number of
  clicks in mouse events, and `VirtListBuilder.crossScrollbar`.
- `yvidtrim` file open dialog on `Ctrl+O`, with output directory settings.
- `yvidtrim` mouse open action for the file dialogs: a double click (the
  default) or a single click opens an entry. Saved as `"mouseOpenAction"` in
  `config.json`.
- `yguilib` resizable dialogs, with a corner `ResizeGrip` and the OS resize
  cursor.

### Changed

- The tabs of the `yvidtrim` Options dialog are as wide as their labels need.

### Fixed

- The active tab of a joined `yguilib` `TabbedPanel` has the panel fill and a
  1px rounded border, matching the panel.

## [0.26.0] - 2026-12-26

### Added

- A tutorial that labels the main controls of the window with arrows, short
  descriptions and their shortcuts, on three animated pages: playback, cut and
  export, options and help. The last one has a panel that lists what is behind
  the Options button: crop, scale, flip/rotate, encode and appearance. A click,
  `Space`, `Enter` or `Right` shows the next page and closes the last one,
  `Left` or `Backspace` goes back, `Esc` or the X button closes it.
- The tutorial opens by itself once, on the first successful start, also for
  existing users (`"tutorialShown"` in `config.json`). It replaces the Help
  dialog of the first launch. Open it again with `--tutorial` or with
  `Show tutorial` in the Help dialog.
- `yguilib` `AttachId` and `AttachedTo`: place a widget over a widget of another
  hierarchy, with a pivot and a target point. `WidgetBuilder` has the shortcuts
  `attachId` and `attachedTo`.
- `yguilib` `KeyEvents.anyKey`: an event for every key without its own binding.
- `yguilib` `DialogHeaderBuilder.extraButton` and
  `TextDialogBuilder.headerButton`: a button next to the Close button.
- `yguilib` `dialogCloseButton` and `closeIcon`: the X button of a dialog
  header.
- `yguilib` Win32-like message box control, with a guidemo page.
- `yguilib` selectable read-only text.

### Changed

- The button that closes a dialog from its title area shows an X instead of
  `Close`. In `yguilib` `DialogStyle`, `closeButtonWidth`, `-Height`,
  `-Radius`, `-Padding` and `-FontSize` are replaced by `closeButtonSize` and
  the `headerButton*` fields.
- The default theme is the high-contrast light theme.

### Fixed

- A tab control scrolls to its active tab only after the final viewport size is
  known, so the tab is no longer partly covered by the arrow buttons when the
  control first appears.
- guidemo message box checkboxes show the current option instead of the
  previous one.

## [0.25.0] - 2026-12-25

### Added

- A light theme with high contrast: black text, darker labels and stronger
  outlines. Choose `Light, high contrast` in the Appearance tab of the Options
  dialog (`"theme": "lightContrast"` in `config.json`). In `yguilib` it is
  `ThemeKind.lightContrast`; guidemo cycles the themes with `Ctrl+T`.
- `yguilib` `Background.openSide` and `Border.openSide`: a side without a line
  and with square corners, to join a neighbour.
- Flat or 3D relief controls: `Controls` in the Appearance tab of the Options
  dialog, saved as `controlLook` in `config.json`.
- `yguilib` `ControlLook` (`ThemeModel.setLook`), switchable while running and
  independent of the dark/light theme; `Background.relief`,
  `WidgetBuilder.relief` and the relief of the button states in `ButtonStyle`.
  guidemo switches it with `Ctrl+Shift+T` or its `Style` button.

### Changed

- Controls have a 3D relief look by default: shaded buttons that sink when
  pressed, and inset fields and scrollbar tracks. The former look is `Flat`.
- The Options dialog looks like a tabbed notebook: the active tab continues
  into the page below it. This is the look of every framed `yguilib`
  `TabbedPanel` without a `panelGap`; other tabs keep the button look.

## [0.24.0] - 2026-12-25

### Added

- `yguilib` default dialog button (`ButtonBuilder.defaultButton`): `Enter`
  presses it whatever is focused, except another push button. A focused text
  field commits first.
- `Enter` confirms the UI scale dialog.

### Changed

- The Jump to timecode dialog has `OK` (`Enter`) and `Cancel` buttons instead of
  `Close`. A rejected entry stays in the field.

### Fixed

- Closing the Jump to timecode dialog after typing no longer jumps.

## [0.23.0] - 2026-12-25

### Added

- `Ctrl+S` or the camera button saves the displayed frame as a PNG in the
  export directory, with crop, rotation, flips and scale applied. The status
  bar reports the result.
- `S` switches scaling on and opens the Scale options with the width field
  focused.
- `R` or the reset button sets Mark In and Out back to the start and end.
- `yguilib` text edits can be read-only: selectable and copyable only.
- `yguilib` `ScrollableTextBox` is selectable; the export log uses it, so log
  lines can be selected and copied.

### Changed

- The crop and scale fields are read-only until their filter is switched on.
  Typing a full-frame crop no longer switches Crop off.

## [0.22.0] - 2026-12-25

### Added

- Characters missing in the UI font, such as Chinese, Japanese, Korean or Greek
  in file names, are drawn with fonts installed on the system. Needs a build
  with `fontconfig`; color emoji fonts are not used.
- `yguilib` frame clock: `requestFrame(maxFps)` and `onFrame` for controllers
  and widget systems. Animations share one time and one render per displayed
  frame instead of running a 16 ms timer each.
- `yguilib` counts draw calls, clip changes and layouts per frame in debug
  builds: shown with debug draw (Alt+F12) and logged with
  `SDL_LOGGING=app=trace`.
- `yguilib` theme model with dark and light palettes for the built-in controls.
  Colors are looked up when painted, so a theme change applies at once.
- `guidemo` light theme, switched live with `Ctrl+T`.
- `yvidtrim` Appearance tab in the Options dialog with a saved theme and UI
  scale.

### Changed

- `yguilib` text edits move the caret, select and delete by whole graphemes, so
  emoji sequences, flags and combining characters are never split. Labels no
  longer split them either when wrapping a long word or adding an ellipsis.
- `yguilib` button and tooltip fades follow the display refresh rate; windows
  ask for vsync explicitly.
- `yguilib` dialogs have rounded borders.
- `yguilib` `ButtonStyle` has focused colors, with defaults for buttons.
- `yvidtrim` colors follow the theme.
- Video playback renders once per video frame instead of twice, and the
  timecode changes together with its frame. `VideoSurface.presentedEvent` is now
  sent before the frame is drawn.
- `yvidtrim` busy spinner redraws 20 times per second instead of about 60, at
  the same rotation speed.

## [0.21.0] - 2026-12-25

### Changed

- `yvidtrim` timecode button has a fixed width, so changing timecode text no
  longer relayouts the whole window, and it fits values such as `-0.5x` and
  seven-digit frame numbers.
- `yguilib` scrollbar thumbs that are not dragged are drawn at whole pixels,
  so playback relayouts about once per pixel instead of on every change.
- `yguilib` reports widget layout and paint changes without `Widget.update`;
  the update checker detects them after each render.
- `yguilib` shares `updateCaption`, `updateVisibility`,
  `updateInputEnabled`, and `assignIfChanged` in `yguilib.widgets.widget_sync`,
  replacing per-view and per-page copies.

### Fixed

- `yguilib` unregistered `WidgetView` error message formats the widget name.

## [0.20.0] - 2026-12-25

### Changed

- `yguilib` control builders (`ButtonBuilder`, `CheckboxBuilder`,
  `ComboBoxBuilder`, `TextInputBuilder`, scrollbars, tab controls, dialogs,
  popup menus, tooltips, and `VirtList`) are composed from shared option
  structs and common control code, instead of separate per-control code.
- `yguilib` `ButtonBuilder` and `CheckboxBuilder` take their options and
  activation as structs.
- `yguilib` `ScrollableTextBox` and `VirtList` share the control root, face,
  tooltip, and scroll tracker code.
- `guidemo` pages use the composed control builders.
- `yvidtrim` overlays and main view use the composed control builders.

### Removed

- `yguilib` `widgets/layout_comp` module.

## [0.19.0] - 2026-12-24

### Added

- `yguilib` generic `KeyEvents` component and `KeyEventsSystem` for
  control-level keyboard handling.

### Changed

- `yguilib` replaces `TabControlKeySystem` and `ScrollableTextBox`'s
  `scroll_textbox_key_system` with `KeyEvents`, and syncs tab controls in
  their controller via `ViewArguments`.
- `yguilib` replaces `ComboBoxComponent` with an icon widget and
  `sizeCaptions`, and draws popup menu check marks as icon widgets instead of
  control-specific painter paths.

### Fixed

- `yguilib` focused text inputs now handle their keys before `KeyEvents`
  controls.

## [0.18.0] - 2026-12-24

### Added

- `yvidtrim` CLI options `--reset-scale`, `--fullscreen`, `--window-size`, and
  `--keys`.
- `yvidtrim` tracks first launch and shows the Help dialog automatically.
- `yguilib` `StateLook` and `StateLookSystem` for state-driven colors (normal,
  hover, checked, pressed, disabled), hover fading via `HoverState`
  (`ButtonBuilder.hoverColors`), and press content offset animation.
- `yguilib` `PressState`, `MouseEvent.click`, `KeyboardEvent.activate`,
  `KeyActivationSystem`, `PressActionSystem`, and `WidgetBuilder.onClick` /
  `onActivate`.
- `yguilib` `ModelRegistry`/`ModelId` (`UiSystem.getModels()`), declared
  events/models, and `ViewArguments` for composite widgets.

### Changed

- `yvidtrim` info strip wraps when the window is narrow.
- `yguilib` replaces `ButtonSystem`/`ButtonComponent` with generic
  `PressAction` and `StateLook` components. Returning to the window with the
  button held and releasing over it counts as a click; auto-repeat stops when
  the pointer leaves.
- `yguilib` rebuilds the checkbox as a composite widget (`CheckboxModel`,
  `CheckboxWidgetView`, `StateLook`) and removes `CheckboxComponent` and
  `CheckboxSystem`. `checked()` and `enabled()` are replaced by `model()`.
- `yguilib` inherits the disabled state from ancestors
  (`isEffectivelyEnabled`) for pointer, keys, focus, text input, and rendering.
- `guidemo` replaces `AnimatedHoverButtonSystem` with `StateLook` hover and a
  `ShimmerSystem`.

### Fixed

- `yguilib` half-pixel offset of the checkbox check mark and `lerpColor`
  returning its end color exactly.

## [0.17.0] - 2026-12-15

### Added

- `yvidtrim` tap or click on the video cycles the viewport UI mode.
- `yvidtrim` GUI paths for keyboard-only actions: jump to Mark In/Out
  buttons, a clickable zoom label toggling 100%/fit, a step mode button
  (frame, half speed, second), and tap-outside-crop viewport UI cycling.
- `yvidtrim` Options setting that makes the Export button dump the plan.

### Changed

- `yvidtrim` the UI scale value in the `Adjust...` dialog is now editable;
  the Options Basic tab shows a static `UI scale: N%` label.

## [0.16.0] - 2026-12-14

### Added

- `yguilib` `UiScaleController` (`yguilib.utils.uiscale`): user UI scaling
  with the `Ctrl+=`, `Ctrl+-` and `Ctrl+0` shortcuts, also enabled in
  `guidemo`.

### Changed

- `yvidtrim` UI scale 2x button on the Options Basic tab is replaced by an
  `Adjust...` dialog for touch screens. Cancel, `Esc` and a backdrop tap
  restore the previous scale.
- `yvidtrim` UI scale commands in `key_bindings.json` are now
  `yguilib.uiscale.up`, `down` and `reset` (were `yvidtrim.cmd.uiScaleUp`,
  `uiScaleDown` and `resetUiScale`). Overrides under the old names are skipped
  with a warning.

### Fixed

- `yvidtrim` playback no longer ends on an invalid audio packet, such as after
  a seek in an AVI with AC3 audio; such packets are skipped and logged. A
  jump-to-timecode seek there shows the new frame again.

## [0.15.0] - 2026-12-13

### Added

- `yvidtrim` timeline shows the playback position with an arrow. The In/Out
  marks are on the same scale as the arrow and the timeline thumb.
- `yvidtrim` jump-to-timecode dialog accepts a frame number with `f`, such as
  `f25`.
- `yvidtrim` UI scale option on the Options Basic tab (a percent field and a
  2x button), saved in `config.json`. `Ctrl+-` and `Ctrl+=` step it through
  browser-like zoom levels, and `Ctrl+0` resets it to 100%.
- `yguilib` switchers can size their card to the largest child, hidden ones
  included. The `yvidtrim` Options dialog uses this to keep its size constant
  across tabs.

### Changed

- `yvidtrim` timecode in the info strip is a button: clicking it opens the
  jump-to-timecode dialog, as the `G` key does. It is larger for touch use.
- `yvidtrim` export options button in the transport bar is wider.
- `yvidtrim` jump-to-timecode dialog is sized to its content.
- `yguilib` scrollbar and tab control arrows are drawn as vector icons.

### Fixed

- `yguilib` mouse, wheel, and pinch positions are converted to layout units on
  input, so hit testing is correct when the UI scale differs from the pixel
  density.

## [0.14.0] - 2026-12-13

### Added

- Zoom mode in `yvidtrim` with pan, pinch-to-zoom, and a status bar showing
  the current zoom level.
- Full preview mode in `yvidtrim`: shows the video as it will be exported
  (crop, rotate, flip, and scale), starting at 100%. Leaving it restores the
  zoom; selecting a crop area turns it off.
- `yguilib` `VideoSurface` gains a `VideoTransform` to crop, turn, mirror,
  and resize its view of a stream.

### Fixed

- Stepped touchpad pinch zoom on Wayland and X11 in `yguilib`: those SDL
  backends report the pinch total since it began, not the change since the
  last update, so the scale is now applied correctly.

## [0.13.0] - 2026-12-13

### Added

- Flip/Rotate tab in the `yvidtrim` Options dialog: mirror the exported video
  horizontally and/or vertically, and rotate it by 90° (either way) or 180°.
  Applied after crop and before scale; any of these re-encodes. The player
  preview does not change.
- Encode tab in the `yvidtrim` Options dialog with "Copy original audio
  stream": a re-encoded export recompresses only the video and stream-copies
  the audio, trimmed to the marked range. `.webm` takes only Opus or Vorbis,
  so other audio is re-encoded with a warning in the export log.
- Apply and Cancel buttons and larger drag handles for crop selection in
  `yvidtrim`.
- Flex wrap layout support in `yguilib`, with a wrapping transport bar in
  `yvidtrim`.

### Changed

- The Basic tab checkbox is now just "Reencode"; the container choice moved
  to the Encode tab.

## [0.12.0] - 2026-12-13

### Added

- Basic, Crop, and Scale tabs in the `yvidtrim` Options dialog. The Scale tab
  sets output width and height, keeps aspect (following the crop size when
  Crop is on), pads to even dimensions, and forces the re-encode export path.
- `C` shortcut in `yvidtrim` to select the crop area from the main screen.
- Export button in the `yvidtrim` transport bar next to Options.
- Rotated and non-square pixel video in `yvidtrim`: Media Information shows the
  display matrix and sample aspect ratio, and preview, crop, and scale work on
  the upright picture at its display aspect.
- `yguilib` button icons (`ButtonBuilder.icon`, `IconComponent`, `IconStyle`),
  with the `yvidtrim` transport glyphs drawn as themeable vector icons
  (`TransportStyle`).
- `yguilib`: `TabbedPanelBuilder` and fluent sizing in builders.

### Changed

- `yguilib` combobox drop-down arrow is drawn as a vector chevron.
- Ctrl+Tab navigation unified across tabbed controls.

### Fixed

- Smart cut holes and repeated frames at export joins in `yvidtrim`. Stream
  copy now uses packet counts, open-GOP leading pictures are dropped at the
  start keyframe, and audio is stream-copied and trimmed separately.
- Smart cut re-encodes head and tail without autorotation and restores the
  rotation on concat for rotated video.
- `yguilib` zero-sized containers were culled before layout; pre-layout now
  runs over all unclipped widgets.

## [0.11.0] - 2026-12-12

### Added

- Interactive crop tool in `yvidtrim`, with drag handles, preview overlay, and
  crop export support.
- Export Options: re-encode with `ffmpeg` to `.mp4` or `.webm` instead of the
  smart cut.
- Configurable key bindings in `yvidtrim` via embedded defaults and user
  `key_bindings.json` overrides.
- `yguilib` input modes, context stack, viewport capture, gamepad and mouse
  bindings, and runtime rebinding (`guidemo` Input Modes page).
- `yguilib`: select-only combobox control.

### Changed

- Default D build switched to DUB (`ldc2`) with Meson reserved for C wrapper
  libraries; added `tools/clean_repo.d`.
- `yguilib`: removed remaining `package.d` modules and gathered built-in widget
  styling into `yguilib.style`.
- Sized the `yvidtrim` Export Options dialog and `yguilib` comboboxes to their
  contents.

## [0.10.0] - 2026-12-12

### Added

- Checkable commands and popup menu items in `yguilib`, with command state
  observed through a `VersionedModel`.
- Keep audio option in `yvidtrim`, with smart cut planner updates.

### Changed

- `yguilib` simplified: built-in `ButtonComponent`, unified `TextInput` and
  `WidgetBuilder.component`, merged tiny modules, and renamed widget component
  modules to `*_comp.d`.
- Accessors renamed to `getXxx`/`setXxx` across `yguilib` and the apps.
- `VideoTransport` moved from `yguilib` to `guidemo`.
- Render and commands modules renamed, and their `package.d` files dropped.

## [0.9.0] - 2026-12-06

### Added

- Command registry in `yguilib` with key dispatch, a Space focus rule, and
  `Button.command()` for binding buttons to registered commands.
- Jump to timecode dialog in `yvidtrim`, opened with `G`.
- Generated key hints and help in `yvidtrim` from the command registry.

### Changed

- `yvidtrim` key handling migrated to the command registry.
- `yguilib` event dispatch now uses capture and bubble phases, typed event sets
  instead of string event names, and a dialog-layer modal barrier with a generic
  dialog cancel event.
- Controller updates are broadcast by default; scrollbar sync workarounds were
  removed.
- Scroll textbox, text input, and button input systems moved into
  `yguilib.widget.internal`, and composite input is routed through widget
  systems.

## [0.8.0] - 2026-12-05

### Added

- Right-bottom drop shadows on popup menus and dialog cards
  (`Background.shadow`, `WidgetBuilder.boxShadow`, `PopupMenuStyle.shadow`,
  `DialogCardBuilder.shadow`).
- Built-in `SwitcherComponent` and `SwitcherModel` in `yguilib.widget`, showing
  at most one direct child widget at a time by name or index, with optional
  hiding when no child is selected.

## [0.7.0] - 2026-12-05

### Added

- Build date and GitHub URL in the `yvidtrim` help popup and `--version`
  output.
- Track-click jump mode (`ScrollbarModel.trackClick`) for `yguilib` scrollbars
  (centering the thumb on click and continuing as a drag), enabled for the
  `yvidtrim` timeline and demonstrated in `guidemo`.
- Component-based UI layers (`yguilib.controls.ui_layers`) for shared
  per-window dialog, popup menu, and tooltip layers, with stacked modal dialogs
  (`yguilib.controls.dialog`) and a `guidemo` Dialogs page.

### Changed

- `yvidtrim` overlays (Help, Media Information, Export) now use the shared
  `yguilib` dialog layer and reusable dialog builders.
- Tooltip components and `TooltipSystem` moved into `yguilib.widget` and wired
  to the shared tooltip layer.

### Fixed

- AV1 VAAPI hardware decoder crash on keyframe-only seek (`J` rewind) in
  `yvidtrim` by dropping non-key video packets instead of setting
  `AVDISCARD_NONKEY`.

## [0.6.0] - 2026-12-05

### Added

- Animated top-right busy spinner indicator over the `yvidtrim` video viewport
  while seek or scrub frame decoding is pending.
- Single-line `TextEdit` widget component/system and composite `TextInput`
  control in `yguilib` with caret navigation, mouse/keyboard selection,
  word/all select, clipboard copy/cut/paste, and a `guidemo` Text Edit page.
- `PopupMenu` control and placement system in `yguilib` with keyboard and
  mouse navigation, anchor clamping, action/closed events, and a `guidemo`
  Popup Menu page.
- Text clipboard API (`clipboardText`) on `yguilib` `UiSystem` and `Window`
  via the private SDL3 wrapper.
- Synthetic media test samples in `test-samples/` covering H.264/AAC,
  long-GOP, audio-only, video-only, and mismatched stream lengths.

### Fixed

- Paused startup, timeline scrubbing, and rewind deadlocking on the audio
  back-pressure threshold for video+audio streams in `yvidtrim`.
- Reverse shuttle/rewind stepping, shuttle UI refresh, and end-of-video
  handling (parking at the end instead of restarting at zero).
- Window resize test reliability in `yguilib`.

## [0.5.0] - 2026-12-05

### Added

- Keyboard focus system in `yguilib` with focus groups, modal focus scopes,
  `Tab`/`Shift+Tab` (within a group) and `F6`/`Shift+F6` (between groups)
  navigation, per-group remembered focus, `FocusRingSystem` focus ring
  rendering, and `Enter`/`Space` keyboard activation for `Button` (plus focus
  integration in `ScrollableTextBox`, `ScrollBar`, and `TabControl`).
- Modal focus scoping for `yvidtrim` overlays (Help, Media Information, and
  Export) with `Tab`/`Shift+Tab`, `F6`/`Shift+F6`, and `Enter`/`Space`
  button activation; main player and transport controls remain non-focusable
  so playback shortcuts stay dedicated to the player.
- Focus groups, `Tab`/`F6` navigation, focus rings, and keyboard button
  activation in `guidemo`.

## [0.4.0] - 2026-12-03

### Added

- Reusable `ScrollableTextBox` composite control in `yguilib` (scroll area,
  wrapping multiline label, vertical scrollbar) with mouse wheel scrolling,
  `j`/`k` and `Down`/`Up` line scrolling, `PageDown`/`PageUp` paging, and
  `Ctrl+Home`/`Ctrl+End` jumps; the Help and Media Information overlays now
  use it.
- `yguilib.utils` package with fluent-built `ScreenshotController` (`F12`
  by default, configurable output directory) and `DebugDrawController`
  (`Alt+F12` by default, multiple debug draw target subtrees), plus a
  `KeyShortcut` helper in `yguilib.events.keyboard`.
- `F12` screenshots and `Alt+F12` debug draw toggle in `yvidtrim`.

### Changed

- `guidemo` uses the shared `yguilib.utils` controllers; its debug draw
  cycle moved from `F1` to `Alt+F12`.

## [0.3.0] - 2026-12-02

### Added

- VAAPI hardware video decoding for playback via FFmpeg, enabled
  automatically when available with software fallback (hardware surfaces are
  downloaded to NV12 system memory and use the regular CPU upload path).
- CLI flag `--sw-decode` to force software video decoding; the chosen decode
  method and reason are logged as a `video decode: ...` info line.

### Fixed

- Mapped `std.logger` levels to the correct SDL3 log priorities in `yguilib`
  (previously every level landed one step lower, e.g. `info` required
  `SDL_LOGGING=app=debug`); `trace` now maps to SDL `TRACE`, with a C
  `_Static_assert` keeping the wrapper enum in sync with `SDL_LogPriority`.

## [0.2.0] - 2026-12-02

### Added

- Build-time version info (`yvidtrim <semver>+<vcsTag>`, `-dirty` suffix when
  uncommitted changes exist) via `-V`/`--version` and Help/Info overlays.
- Output directory CLI flag `-d`/`--output-dir` for auto-named smart-cut
  exports (validated as an existing directory, mutually exclusive with `-o`).
- Audio mute toggle via `M` shortcut and `Mute` transport button, with `MUTED`
  HUD badge feedback.
- Fullscreen toggle via `F` shortcut and `Full` transport button, with `Esc`
  fullscreen exit after modal overlays and WM fullscreen state sync.
- Viewport UI mode cycling via `V` (`full` -> `videoOnly` -> `videoTimeTopLeft`
  -> `videoTimeBottomRight`) with corner-anchored timecode overlay.

### Fixed

- Preserved full stretched height for dual-anchored (`top` + `bottom`)
  auto-height containers in `yguilib` `LayoutSystem` (fixing modal overlay
  backdrops covering only the upper portion of the viewport) and re-applied
  anchors when auto-height changes.

## [0.1.0] - 2026-12-02

### Added

- Initial `yvidtrim` frame-accurate, keyboard-driven video trimmer in D.
- Independent `yguilib` retained-mode GUI library with OpenGL ES 2/3.1
  rendering, flexbox/anchor layout, widgets, scrollbars, `VirtList`, and
  tooltips.
- Private C wrappers (`yvidtrim-clibs` and `yguilib-clibs`) for FFmpeg media
  probing/decoding, SDL3 windowing/audio, SDL3_ttf, and SDL3_image.
- J-K-L shuttle playback (up to +-32x, `K` + tap frame step, `K` + hold 0.5x
  slow motion), `[`/`]` and arrow frame stepping, Mark In/Out (`i`/`o`),
  loop toggle (`Shift+L`), and timeline scrubbing.
- GOP-boundary smart-cut export planner (`Enter` stdout command dump, `q`
  exit dump for unexported marks) and background export runner with progress
  and log overlay (`Ctrl+Enter`).
- Modal Help (`?`) and Media Information (`Ctrl+Alt+I`) overlays with
  embedded version banner.
- CLI flags `-o`/`--output`, `-y`/`--overwrite`, `-h`/`--help`, and
  `-V`/`--version` reporting `yvidtrim <semver>+<vcsTag>`.
