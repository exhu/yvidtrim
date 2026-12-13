- yvidtrim: support jump to frame number in jump to timecode dialog;
frame format instead of time code is recognized by first letter 'f', e.g. "f25"
jumps to frame 25. Add a hint text to that dialog that frame number may be entered this way.

- yvidtrim: add option to scale interface (user scaling) in Basic tab in options
dialog: add text field for percent scaling input, and a button "2x" near that
field, that puts 200% there , stored and loaded on start from the config.json
beneath key_bindings.json

- yvidtrim touch support and small window layout: make sure the ui fits at
  800x480 (raspberry pi touch display) with maximum usability, and stays
  usable in smaller windows (or has a switchable layout). Measured at commit
  18679b9 (2026-12-13) by offscreen rendering at 800x480 and 640x400: at
  800x480 the main view and all dialogs fit; the items below are open.
-- touchscreen pinch zoom (`events/internal/touch_pinch.d`) is untested on
   hardware
-- touch targets: transport buttons are 36x28 px, about 7x5 mm on the 7"
   display (usual target about 9 mm); review the other controls too
   (28 px checkboxes, fields and Close buttons, timeline scrollbar)
-- compact layout chosen by window width: larger buttons in two rows, or the
   less used ones behind a menu. The single-row bar needs about 772 px (only
   ~28 px spare at 800), so buttons cannot just grow in place
-- smaller windows: at 640x400 the transport bar now wraps onto a second row,
   but the end of the info strip (duration, file name) is still cut off
-- help dialog at 640x400: some shortcut lines ("J", "L") lose their column
   alignment
-- window size or fullscreen launch option (always opens at 1280x720)
-- text entry without a keyboard: jump to timecode, crop and scale fields
   need an on-screen keyboard (untested) or touch-friendly input; jump to
   timecode also has no button to open it

- yvidtrim: grow the reencoding export path (`yvidtrim.reencode`, today
  ffmpeg defaults to .mp4/.webm): codec selection, crop, scale etc. Such
  modifications (future features) require the reencoding path; with only
  in/out points set, smart cut stays the default.

- excessive helpers in registry.d, think if they are necessary, because they just wrap
a function call, e.g.

  void bindKey(in KeyBinding b) {
    bindInput(inputBindingFromKey(b));
  }

- thoroughly review components and widgets, probably there should not be Button
and Checkbox components, as they are a composite system.

- yguilib.render should be a separate 2d graphics library at some point, but it must play nicely
with custom opengl code, so need to design carefully later, first it must have proper extension points
to allow direct opengl, shaders usage, then it can be extracted into a lib.

- build widget library
-- edit field: single-line `TextInputBuilder` done (clipboard shortcuts,
  optional context menu); still missing multiline edit and edit field focus
  escape support
-- yes/no dialog
-- file selection dialog

- assets management (transparent mapping to embedded import string and file stream data)
- extended font management (proper name, styles)

- invent a text format to construct widget trees to allow for visual editing
