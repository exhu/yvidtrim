- yvidtrim touch support and small window layout: make sure the ui fits at
  800x480 (raspberry pi touch display) with maximum usability, and stays
  usable in smaller windows (or has a switchable layout). Measured at commit
  18679b9 (2026-12-13) by offscreen rendering at 800x480 and 640x400: at
  800x480 the main view and all dialogs fit; the items below are open.
-- Checked that it actually works like on amd64 desktop, plus pinch zoom works
as expected, interface scaling has a minor problem: after clicking 2x button in
options we cannot cancel that via touchscreen because the button becomes
displayed beyond the visible area. Change 2x button caption to "Adjust..." and
make it display a new modal dialog always at the top-left corner of the window
with two larger buttons for selecting ui scaling with the current percentage label
in between like:`[-][100%][+]`, and `Cancel`, and `Confirm` buttons beneath (tapping backdrop
closes the dialog cancelling changes).
-- window size or fullscreen launch option (always opens at 1280x720)
-- touch targets: transport buttons are 36x28 px, about 7x5 mm on the 7"
   display (usual target about 9 mm); review the other controls too
   (28 px checkboxes, fields and Close buttons, timeline scrollbar)
-- compact layout chosen by window width: larger buttons in two rows, or the
   less used ones behind a menu. The single-row bar needs about 772 px (only
   ~28 px spare at 800), so buttons cannot just grow in place
-- smaller windows: at 640x400 the transport bar now wraps onto a second row,
   but the end of the info strip (duration, file name) is still cut off; at
   1280x720 with 200% UI scale the Out time is clipped
-- help dialog at 640x400: some shortcut lines ("J", "L") lose their column
   alignment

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
