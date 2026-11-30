# Phase 02: guidemo mirror view, docs, TODO.md

Overview: `plans/video-shared-stream.md` (read its Context, Decisions and
Shared Rules first). Depends on phase 01 (`VideoStream`, per-view
`VideoSurface` with `tint`, builder `videoSurface(VideoStream)` and
`videoTint`).

Read first: `source/guidemo/pages/video_page.d`, `video_controller.d`,
`video_producer.d`, `documentation/video_playback_architecture.md`,
`ARCHITECTURE.md` (it is at 249 lines; must stay under 250).

## 1. guidemo video page
- Phase 01 already builds the main player from an explicit
  `VideoStream`; reuse that stream.
- Add a small second view ("mirror") of the same stream elsewhere on the
  page, e.g. `VideoFit.cover` and a visible `videoTint`, without a
  presented event. Keep the layout inside the existing page area; if
  the player card has no room, shrink something rather than overlap.
- The controller's clock notifications (`notifyVideoClockChanged`) need
  only the main view; verify pause/seek/step update both views.
- Update page docs/comments and the page unittest (both widgets have a
  `videoSurface` with the same `stream()`).

## 2. Docs
- `documentation/video_playback_architecture.md`: sections 2 (modules:
  `VideoStream`), 3 (data flow: one consumer per queue, N views),
  6 (scheduling per stream, wake owner re-pointing), 7 (rendering: one
  upload, per-view fit/letterbox/tint), 9 (guidemo mirror view), 11
  (remove/adjust any single-view limitation), 12 (new tests). Use ASCII
  diagrams, 80-col lines.
- `documentation/video_playback_architecture_comments.md`: replace
  `VideoSurface.seenGeneration` with `VideoStream.seenGeneration`.
- `ARCHITECTURE.md`: line 61 mention `VideoStream`; edit in place, do
  not add lines.

## 3. TODO.md
Remove the `VideoSurface` shared-source item (it points to this plan).

## 4. Verify
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`.
Run guidemo briefly if a display is available (optional). Append
deviations to the overview's Notes and set phase 02 status to done.
