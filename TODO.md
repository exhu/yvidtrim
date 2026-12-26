- remove boilerplate (@documentation/cut-boilerplate-tips.md)

```
so it is costly to remove bool type for updateView

  Actually, the opposite — removing the bool return value from updateView() makes things less costly, not more.

  Right now:

  • Returning true from updateView() when no widget is dirty forces UiSystem to enter updateAndRender(), which runs all 11+
  preLayout scans (and debug update-checker snapshots) even though layout and render are immediately skipped.
  • Returning false skips updateAndRender() — which is the exact same thing that happens with void updateView() when no widget was
  marked dirty via Widget.update(...).

  With void updateView():

  • Widget changed? Widget.update(...) sets isTreeDirty() / isTreeLayoutDirty() -> treeNeedsRender is true -> preLayout, layout (if
  needed), and render run.
  • Nothing changed? Neither isTreeDirty() nor isTreeLayoutDirty() is set -> updateAndRender() is skipped completely (zero
  preLayout cost).

  The only case you'd want to preserve is something that genuinely needs preLayout without calling Widget.update(...) (if any
  exists) — otherwise removing bool only removes wasted preLayout passes.
```

- ping-pong preview loop, export: makes video loop (no sound) -- normal in-out
  video + backwards
- playback speed filter (slowmotion/quick play, no sound)
- preview video files in file open dialog
- RTL layout and text support to yguilib and yvidtrim

- excessive helpers in registry.d, think if they are necessary, because they
just wrap a function call, e.g.

  void bindKey(in KeyBinding b) {
    bindInput(inputBindingFromKey(b));
  }

- thoroughly review components and widgets (done: button, checkbox, menu check
mark, combobox, tabs and text box keys are built from generic components).
`PopupMenuSystem` and `DialogLayerSystem` stay; the dialog Esc could move to
`KeyEvents`.

- decide on hover colours for yvidtrim buttons (`ButtonBuilder.hoverColors`).

- yguilib.render should be a separate 2d graphics library at some point, but it
must play nicely with custom opengl code, so need to design carefully later,
first it must have proper extension points to allow direct opengl, shaders
usage, then it can be extracted into a lib.

- build widget library
-- edit field: single-line `TextInputBuilder` done (clipboard shortcuts,
  optional context menu); still missing multiline edit and edit field focus
  escape support

- assets management (transparent mapping to embedded import string and file
  stream data)
- extended font management (proper name, styles)
- color emoji: scale bitmap font images, draw them without the text colour

- invent a text format to construct widget trees to allow for visual editing
