- yvidtrim: add zoom mode for video playback display. Currently it
stretches/shrinks video frame to fit the window, let there be 1:1 scale
(centered), custom zoom in/out (for zoomed video support dragging it
around/panning if it does not fit the window (show scrollbars when it does not
fit as well). Key '1' resets zoom to 1:1 scale, '2' sets to fit (stretch or
shrink, display as it currently works). Crop mode works in the same zoom as in
normal mode.  Mouse wheel and/or keys '-' (decreese) and
'=' (increase, also '+') (stepped by logarithmic scale) on video display
control, and mutitouch gesture (smoothly) select zoom value.
Add status bar below transport controls which displays zoom value, reencoding, keep audio status.
Zoom scale is displayed below transport button row. Near the zoom
scale value reencode status is displayed ("Reencode/Smartcut" as a word). Zoom scale
displayed as a numeric label with percents. Keep audio status is displayed with an icon. Hint text
over icon explains the meaning.

- yvidtrim full preview mode: see how crop, flip, rotate, scale affect the final result (zoom is reset to 1:1) toggle with 'P', add a button to transport panel. Entering crop mode switches off full preview mode.

- yvidtrim touch support and small window layout: make sure the ui fits at
  800x480 (raspberry pi touch display) with maximum usability, and stays
  usable in smaller windows (or has a switchable layout). Measured at commit
  18679b9 (2026-12-13) by offscreen rendering at 800x480 and 640x400: at
  800x480 the main view and all dialogs fit; the items below are open.
-- touch targets: transport buttons are 36x28 px, about 7x5 mm on the 7"
   display (usual target about 9 mm); review the other controls too
   (28 px checkboxes, fields and Close buttons, timeline scrollbar)
-- compact layout chosen by window width: larger buttons in two rows, or the
   less used ones behind a menu. The single-row bar needs about 728 px (only
   ~70 px spare at 800), so buttons cannot just grow in place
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
