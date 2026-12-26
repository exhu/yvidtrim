- yvidtrim: codec selection: add to options dialog's Encode tab video and audio
codec selection (combobox with checkbox and labels, add mkv container to
container combobox): mp4: x264, x265 for video, aac for audio; mkv: vp9, av1, prores,
opus, pcm, flac.  Quality or bitrate selection (mkv: audio: opus 96 kbit, video:
av1, quality 31 as default?). Support only most popular combinatins necessary,
anything extra special can be always done via editing exported ffmpeg command
line, and launching it manually later without yvidtrim.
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
