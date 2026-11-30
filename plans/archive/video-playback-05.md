# Phase 05: Documentation

Part of `plans/video-playback.md` (read its "Shared Rules" and "Notes"
for deviations made in phases 01-04). Markdown: ASCII diagrams, 80-col.

Read the code as built:
- `yguilib/source/yguilib/video/*.d`
- `render/video_texture.d`, `YuvPipeline`, `Renderer.drawVideo`
- `widget/video_components.d`, `widget/internal/video_system.d`
- the painter hook
- `source/guidemo/pages/video_*.d`
- the scrollbar drag event

## 1. documentation/video_playback_architecture.md (new)
Summarise the implementation as built, for future reference:
- Scope: what yguilib does (presentation) and what it doesn't (decoding,
  audio, seeking the decoder).
- Modules and ownership, as a table or tree with one line each.
- The thread diagram: producer to queue to `VideoSystem` to painter and
  `Renderer`, and the wake path via `sendAppEvent`.
- Frame lifetime and release rules (who releases, on which thread, push
  ownership results).
- The generation and seek protocol, step by step, including
  `seenGeneration` and why stale presented events are ignored.
- Scheduling: one-shot timers at the next pts, no timer while paused, the
  wake on an empty queue, `notifyVideoClockChanged`.
- Rendering: plane textures, the YUV shader, colour matrices, fit and
  letterbox, clip and transform behaviour.
- Audio sync for clients: implement `MediaClock` from the audio device
  position (the yvidtrim plan) and control pause and seek in the client.
- What the guidemo Video page demonstrates, and how its controller uses
  the protocol.
- Extension points: DMA-BUF/VAAPI import (`storage = dmaBuf`, hold plus
  fence), PBO uploads, P010/HDR, and partial redraw.
- Testing: where the unit and GL tests live.

## 2. documentation/video_playback_design.md
In the section 4 `VideoSurface` code block, give `seenGeneration` this
short doc comment, matching the code:
```d
  /// Generation of the last presented frame. A newer queue generation
  /// means a seek is pending: its first frame is shown at once,
  /// ignoring pts and pause.
  uint seenGeneration;
```
Also add a one-line note at the top that points to
`video_playback_architecture.md` for what was actually built.

## 3. ARCHITECTURE.md
- Add `video/` (frame, frame_queue, clock), `render/video_texture.d`,
  `widget/video_components.d` and `widget/internal/video_system.d` to the
  tree, plus guidemo's `video_*.d` pages.
- Add a short **Video** paragraph (about 5 lines) in the render pipeline
  section that points to `documentation/video_playback_architecture.md`.
- Keep the file under 250 lines (check with the `check` skill).
- Correct any statement that is now outdated, for example the
  yvidtrim-clibs "FFmpeg future" note can stay as it is.

## 4. TODO.md
Replace the line "- video player component and system is external to
yguilib to be independent from ffmpeg" with "- video: presentation
(VideoSurface/VideoSystem) in yguilib; decoder (FFmpeg) and audio clock
in yvidtrim".

## Verify
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes
(the doc and ARCHITECTURE.md checks included).

## Report
List the files changed in a few lines.

## Addendum: known limitation to document
The VideoSystem wake is a view event (`"yguilib.videoSystem.wake"`) that
passes through user controllers before `UiSystemController` forwards it
to systems; a controller that consumes all view events would starve it.
Document this under "Known limitations / future work" (a system-only
event route, e.g. a dedicated `AppEvent` kind).
