# initial plan
yvidtrim accepts a video file name via command line.

functions:
- play, pause, scrub video, begin/end, next/prev frame via gui buttons and keyboard
- set in-out marks (first and last frames of the final video)
- toggle loop playback between in-out
- export video without reencoding if in-out match keyframes, if not, reencode only necessary parts
see `ffmpeg_smart_cut_implementation_concept.md` via launching ffmpeg, or only prints necessary ffmpeg commands to stdout for user to be able to tweak.

Main window is resizable, using Flex and other
yguilib's layout components make interface expand/shrink with the window size.

Main screen displays video frame, play/pause, fast forward, rewind, buttons and a scrollbar to
scrub the video, in and out mark gui buttons, loop button. Also displays current time code and
mark-in and mark-out positions.

Add a hint layer to display text hover hints over buttons or lables that don't fit.

Add a popup layer that displays help text (multiline text labels) when user presses ? (both keyboard symbol "?" and add a gui button in the same row as play, fast forward etc.), which documents
all keyboard shortcuts, make text inside a scrollable container.

loop button toggles loop between in-out marks, and must be visually distinct to convey on/off state.

keyboard shortcuts:
- i, o for in and out points (swap in-out marks if necessary to ensure in mark is earlier than out in time)
- j-k-l seek control (back, stop, forward; multiply speed) see "Industry-Standard J-K-L Transport Shuttle" in `video_editor_scrubbing_controls_design_guide.md`
- alternative: [,] for per frame seek
- enter - dump ffmpeg commands to stdout necessary to do smartcut selected in-out fragment (initially in-out are set to start and end of video)
- ctrl+enter - dump ffmpeg commands to stdout AND run them, show a new gui layer with scrollable multiline text that displays ffmpeg stdout/stderr, if ffmpeg's stderr displays progress, then show progress bar or text line at the screen bottom (below scrollable stdout area).
- i - displays info layer about the video: codecs, streams, fps, resolution

# implementation details
wrap necessary ffmpeg C functions to be called from yvidtrim D similar to how sdl is used by yguilib.

make a module that gets file info via ffmpeg libs, similar to
ffprobe: codecs, fps, duration information.

make a module that provides a class to keep a video file open to seek(back, forward), play, pause,
to use decoder in a worker thread in order to not block gui, and use yguilib.video interfaces and
helpers to integrate with yguilib's VideoSurface.

make a module that does smartcut of the video.

implement audio playback via sdl, audio is the clock source for video sync.
