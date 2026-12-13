- yvidtrim: smart cut joins leave video holes and repeated frames. All codecs
  and containers are affected; HEVC .mp4 merely shows it as "non monotonically
  increasing dts" in `ffmpeg -v error -i out.mp4 -f null -`. Repro: upright
  copy of `test-samples/rotated270_hevc_aac_10s.mp4`, in 1 s, out 7 s: 153
  frames instead of 151.
  Causes: `-to` on a stream copy cuts by dts and overruns the end keyframe;
  audio in the intermediate parts shifts video at the joins; open-GOP HEVC
  keyframes have leading pictures.
  Fix (tried by hand with ffmpeg 6.1.1, `smartcut/planner.d`):
	- cut the body by packet count (`-frames:v`) instead of `-to`
	- open GOP: drop the first keyframe's leading pictures from the body
	  (`-bsf:v noise=drop=lt(pts\,startpts)`), start the tail at the first
	  leading picture of the end keyframe; the keyframe index needs packet
	  counts and leading picture times
	- concat video-only parts and take the audio from the source in the final
	  step, stream-copied: no `-ss` on that input (with `-c copy` it starts
	  at the preceding video keyframe), trim with `-bsf:a noise=drop=...`
	  and `setts` instead
	- check the plain stream-copy export too, it also uses `-to` (untested)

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
