# Phase 1: yguilib core

Overview: [access-keys.md](access-keys.md).

## Behaviour

- Exactly Alt (left or right; no Ctrl/Shift/Gui/AltGr `mode`) plus an ASCII
  letter or digit. Matched by keycode, as the message box letters are.
- Only controls in the current focus scope (`scopeRootFromRoot`: the shown
  dialog, else the window root) that are visible and enabled. So each Options
  tab has its own set of letters.
- One match, `activate`: focus it, then press it like Enter does: pressed look
  while held, fires on release (or on press for `PressTrigger.press`). Focusing
  first makes an edited text field commit before "OK" runs, as a click does.
- One match, `focus` (labels of text fields and comboboxes): focus the target.
  A combobox is not opened; Space, or Enter if the dialog has no default
  button, opens it as now.
- Wins over command bindings and controllers. Off while a popup menu is open or
  a viewport is captured.
- Underlined letter: the first one that starts a word, else the first
  occurrence, ignoring case ("**C**opy", "Export button **d**umps"). A key
  that is not in the caption, or is cut off by the ellipsis, still works but
  has no hint.
- `windowFocusLost` (Alt+Tab) ends the reveal.

## Work

**Component**, `widgets/input_comp.d`, plus the `accessKey` field in
`WidgetComponents` (`widgets/widget.d`). It sits on the widget whose
`TextLabel` shows the letter:

```d
final class AccessKey : WidgetComponent {
  enum Action { activate, focus }
  char key;                  // lower-case ASCII letter or digit
  Action action;
  @SerIgnore Widget target;  // null = the owner
  bool isShown;              // written only by AccessKeySystem
  static AccessKey activating(char key, Widget target);
  static AccessKey focusing(char key, Widget target);
}
```

The factories lower-case and assert the key. Check that
`internal/serhelpers.d` handles a `char` field.

**System**, new `widgets/internal/access_key_system.d`, `AccessKeySystem`:

- *Capture pass*, before the popup menu (new priority constant -300 in
  `widgets/system.d`), so it sees Alt go up while a menu is open. It tracks
  Alt from key events and `windowFocusLost`, and asks for a render when that
  changes. It never consumes Alt itself.
- On Alt+key it collects the matches in tree order and activates, focuses or
  cycles from the focused one. It consumes the key, and repeats without an
  action. It also drops a `textInput` that follows until that key goes up, so
  the letter is not typed into the field just focused.
- *preLayout*, after `SwitcherSystem`: sets `isShown` of the visible access
  keys and calls `update(WidgetUpdateScope.visuals)` only on those that change,
  so a dialog opened with Alt held is right too, and Alt without access keys
  repaints nothing.
- Gets `PopupMenuSystem` (`getOpenMenu()`) and `KeyActivationSystem` from
  `UiSystemImpl`, where it is registered.

**Reused / changed**

- `key_activation_system.d`: replace `isDefaultPress` with a small enum
  (`focused`, `defaultButton`, `accessKey`) and add
  `pressByAccessKey(Widget, Scancode)`. The existing key-up path, `PressMark`
  and `PressActionSystem` do the rest. An `accessKey` press also sends
  `KeyboardEvent.activate`, which checkboxes use.
- `command_key_system.d`: move `modBitFromKey` to `events/keyboard.d` and use
  it from both systems.
- `widget_painter.d` `drawTextLabel`: when `isShown`, draw the underline with
  `Renderer.drawRect`, placed with `measureTextWithFont` and `Font.getAscent`
  (raster pixels: divide by the scale). Drawn here and not in a later render
  pass, so it follows clipping, the button sink and overlapping widgets.
- `style.d`: `AccessKeyStyle` (line width, gap below the baseline).

**Builders**: `ButtonBuilder.accessKey(char)` and
`CheckboxBuilder.accessKey(char)` (the component goes on the label child, with
the root as target). A field label uses
`label.components.accessKey = AccessKey.focusing('t', field)`.

**Tests**: match rules (Ctrl+Alt, AltGr, repeat); hidden, disabled and
out-of-scope controls; button, checkbox and command button fire once; duplicate
cycling; dropped `textInput`; open menu; reveal on, off, on focus loss and for a
dialog opened with Alt held; letter choice in captions; an edited text field
commits before the pressed button's event; an offscreen GL test of the
underline.

## Notes from exploration

- `updateAndRender` (`system_pipeline.d`) runs `preLayout` before it checks
  whether the tree is dirty, so returning `requestUpdateView` from the capture
  pass is enough to get `isShown` updated.
- The mod mask of an Alt key down/up event may or may not include Alt itself:
  that is what `modBitFromKey` corrects.
- `TextEditSystem` polls the focus in its capture pass (0), before
  `KeyActivationSystem` (2) sees the key go up. This is why the text field
  commits before the button event; keep it so.
- `FocusSystem.focusWidget` ignores widgets that cannot be focused. A button
  built with `withFocusable(false)` must still be activated, and cycling must
  skip such a target rather than get stuck.
- Two access keys with the same target (label and control) are one match.
- `UpdateChecker` does not need to know `isShown`.

## Rules for this phase

- Read `AGENTS.md` and `codestyle.md` first; 80 columns.
- Do not commit, push or start further agents. Leave the work in the tree.
- Verify with `rdmd .agents/skills/build-and-test/scripts/run_verify.d
  --checks` under a timeout of at most 600 s. Never write test output to
  files. Prefix any direct test or app run with `SDL_VIDEODRIVER=offscreen`:
  GL windows have crashed the live desktop.
- Report changed files, test results, and any deviation from this file.
