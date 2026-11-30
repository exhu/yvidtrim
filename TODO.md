# VideoSystem related

- add event kind WidgetSystem, e.g. to pass wake events for systems, currently only for
VideoSystem.wakeEventName ("yguilib.videoSystem.wake")

- log message from running guidemo: [yguilib.internal.memstats.logMemStats] Texture stats (RGBA8 textures only): max memory=2.57 MiB, max count=7, largest=512x512 (1.00 MiB), smallest=64x64 (16.00 KiB)
mentions RGBA8 textures only, are video textures not tracked? Should also account for yuv etc. video textures.

- can VideoSurface be used for the same video source? i.e. will it work correctly for the same
shared video queue, e.g. to play back the same video (same source buffers, same time of the frame) but with different sizes and placement or effects on the screen?

- possible duplicated code: there's RingBuffer in allochelpers.d, and
also looks like ring buffer adhoc implementation in as VideoFrame[]
ring in frame_queue.d; if current implementation in allochelpers.d is missing,
move there that ring buffer impl for yguilib users to reuse, e.g. when implementing decoders.

- explain onWake callback in frame_queue

- explain why event instead of a callback from WidgetComponent in
  video_system.d sendAppEvent(ViewAppEventBuilder(wakeEventName)..): is it because we need to sendAppEvent to wake the main thread, which thread is it called from?

- also do we need event in VideoSurface.presentedEventName or a callback would fit it?
Video playback is somewhat independent of user input, however logic should be updated
from handleEvent or onTimer in controller. (see video_controller.d in guidemo)

- guidemo: video_producer.d, video_controller.d, think what reusable interface
and helpers can be extracted to assist in future implementation of decoder calls
to ffmpeg, so that client code does not reinvent

# END of video related tasks/questions

- build widget library
-- checkbox
-- combobox
-- focus system (tab/shift-tab)
-- edit field, including multiline edit, edit field focus escape support
-- ff/rewind knob for scrubbing video
-- yes/no dialog
-- file selection dialog
- styles

- video: presentation (VideoSurface/VideoSystem) in yguilib; decoder (FFmpeg)
  and audio clock in yvidtrim


- assets management (transparent mapping to embedded import string and file stream data)
- extended font management (proper name, styles)
- define modal controller rules (some controllers must still handle events, when modal is active)
- add modal dialog displayed by model on key (and closed by click)
- focus
- modal dialog
- text input

- invent a text format to construct widget trees to allow for visual editing

------------
Noted for future, discarded for now:
looks like does not fit the proper paradigm, it should be a system rather than
a controller for multiple controls like hover effect, however can be used
to accept data model name and resolve field names to controls:
	- WidgetViewController to support controllers that only need Widget as a view and
	registered via registry. --
	- addView method may support multiple Views or error if already added view

- add named controller registry and wiring logic, so that View.addToController is used
instead of manually adding views to controllers for HoverButton
- check if it's ergonomically better
- the controller stack is still manipulated manually by the code (View components do not push/pop them),
however named controllers should be created in advance and live in the runtime registry.

- discarded for now:
	- composite controller? e.g. a modal dialog owns several controllers so that the stack can skip
	all events when a modal controller is active?
	- add to View component controller name, so user registers a map of controllers and then
	views and controllers are automatically pushed -- can be problematic if the widget should be
	visible but change behaviour? Modal component?

	if view requests controller push, and controller can hide view, then there's cycle.
