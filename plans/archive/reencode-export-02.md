# Phase 2: `yvidtrim.reencode` module

Repo root: `/home/yur/agy-projects/yvidtrim`. Read `AGENTS.md` and
`codestyle.md` first. Do not commit.

## Goal
A second export path beside smart cut: a single ffmpeg step reencoding the
In/Out range with ffmpeg's default codecs into `.mp4` or `.webm`. Pure
planning only; phase 3 does the app wiring.

## `source/yvidtrim/reencode.d` (module `yvidtrim.reencode`)
- `enum ReencodeContainer { mp4, webm }`, a function giving its extension
  (".mp4" / ".webm"), `ReencodeRequest` (fluent `with...`, like
  `SmartCutRequest`: media info, input and output path, mark in/out,
  keepAudio, container), `buildReencodePlan`.
- Returns the existing `SmartCutPlan` from `smartcut/planner.d` with a new
  `Mode.ffmpegDefaults` and one `SmartCutStep` (with `durUs`), so
  `ExportRunner`, progress, log and stdout dump work unchanged. No type
  renames.
- Command, with no codec or quality flags:
  `ffmpeg -y -ss IN -i src -t DUR -map 0:v:0 -map 0:a? out.ext`
  - no audio map (only when there is audio) and `-an` when keepAudio is off
  - `-movflags +faststart` for mp4
  - audio-only media: `-map 0:a` instead of the video map

## `source/yvidtrim/smartcut/planner.d`
- Factor the In/Out to start/end computation out of `buildSmartCutPlan`
  (video and audio-only) and share it, so both paths cut the same range.
  Smart-cut behavior must not change.
- Expose it, `formatSecondsUs` and `appendFaststart` as `package(yvidtrim)`.
- `OutputPathRequest.withExtension` (empty = current behavior):
  - auto names use that extension, including the collision suffix
  - explicit `-o` path: swap its extension (append if none). If it already
    matches (ignoring case) return it unchanged, as today. If it was swapped
    and the result exists and overwrite is off, use `_2`, `_3`, ... suffixes.
  - update `resolveOutputPathWithCheck` and its doc comment.

## Tests
argv for both containers, keepAudio off, audio-only, output paths (auto,
explicit swap, explicit matching, collisions, overwrite).

## Docs
Add `reencode.d` to `ARCHITECTURE.md` (keep it under 250 lines).

## Verify
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes
(use a timeout; never tee test output to files).

## Report
The public API as built, files changed, verify result, anything left undone.
