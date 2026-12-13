- yvidtrim: HEVC smart cut to .mp4 gives timestamp errors. Decoding the
  output (`ffmpeg -v error -i out.mp4 -f null -`) reports "non monotonically
  increasing dts"; .mkv output is clean. Not caused by rotation: an upright
  copy of `test-samples/rotated270_hevc_aac_10s.mp4` does the same (in 1 s,
  out 7 s, so head and tail are re-encoded).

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
