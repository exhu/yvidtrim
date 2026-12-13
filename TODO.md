- add export button to main screen (currently export is triggered only by ctrl+enter).

- yvidtrim: rotated mobile videos. Probe reports the unrotated size while
  ffmpeg autorotates on re-encode, so crop and scale likely see width and
  height swapped; read the rotation metadata when probing.

- yvidtrim: non-square pixels in crop/scale. Probe does not read the sample
  aspect ratio, so scale's "Keep aspect" uses stored pixel sizes and
  `setsar=1` drops the SAR, distorting anamorphic sources.

- flip/rotate tab to yvidtrim options:
	- flip/mirror filter checkboxes (vertical, horizontal or both)
	- 90/180/270 degree rotate filter (do we need counter-clockwise?): checkbox and combobox with the variant to apply
	- do we need ordering for those two, which is first: mirror or rotate?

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
