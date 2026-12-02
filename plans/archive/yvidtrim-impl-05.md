# Phase 5: Smart Cut Planner & Async Runner

Implement the GOP smart-cut planner (`smartcut/planner.d`) and async `ffmpeg`
process runner (`smartcut/runner.d`).

Read `codestyle.md` before writing code. Key rules:
- Max 80 cols per line, 2-space indent, LF line endings, `{` on same line.
- No `get*`/`set*` prefixes, no consecutive caps (`Gop`, `Ffmpeg`, `Pid`, not
  `GOP`/`FFmpeg`/`PID`), no default params, no `out` params, no overloaded
  methods, `<= 3` ctor args (`*Params` structs), `public:`/`protected:`/
  `private:` section labels, scoped heavy `std.*` imports, functions <= 50
  lines, non-null asserts + `invariant` blocks.
- Do NOT run `git commit` in this subagent.

## Tasks

### 1. `source/yvidtrim/smartcut/planner.d`
- Filename & timestamp formatting:
  - `string formatFilenameTimestamp(long us)`: `HHMMSS_mmm` (rounded to ms).
  - `string resolveOutputPathWithCheck(string inputPath, string explicitOutput,
    bool overwrite, long markInUs, long markOutUs,
    bool delegate(string) existsFn)` and `resolveOutputPath(...)`:
    - Default `<dir>/<stem>-<hhmmss_sss>-<hhmmss_sss>.<ext>`.
    - Collision avoidance (`!overwrite` when default or auto-named exists):
      append `_2`, `_3`, ... before `.<ext>`.
- Types:
  - `struct SmartCutStep { string description; string[] argv; long durUs; }`
  - `struct SmartCutPlan` with `enum Mode` (`streamCopy`, `fullReencode`,
    `hybridSmartCut`, `audioOnly`), `outputPath`, `tempDirName`,
    `concatEntries`, `steps`, `warnings`.
  - `struct SmartCutRequest` (fluent struct: `mediaInfo`, `keyframes`,
    `inputPath`, `outputPath`, `markInUs`, `markOutUs`).
- `SmartCutPlan buildSmartCutPlan(in SmartCutRequest req)`:
  - Export range `[tStart, tEnd)`: `tStart = markInUs`; for video
    `tEnd = min(durationUs, markOutUs + frameDurationUs)`; for audio-only
    `tEnd = markOutUs >= durationUs ? durationUs :
    min(durationUs, markOutUs + frameDurationUs)`.
  - Audio-only: 1 step stream copy (`-map 0:a -c copy -avoid_negative_ts`).
  - Video GOP partitioning (`eps = max(1_000L, frameDurationUs / 2)`):
    - `k1`: earliest keyframe `>= tStart - eps` (or `durationUs`).
    - `k2`: latest keyframe `<= tEnd + eps` (or `0`).
    - `startOnKey`, `endAtEof`, `endOnKey` per Section 8.1.
    - Scenario B (`startOnKey && endOnKey`): 1 step stream copy.
    - Scenario C (`k1 >= tEnd - eps || k1 >= k2`): 1 step full re-encode.
    - Scenario A: optional Head re-encode `[tStart, k1)` -> `part_head.<mid>`,
      optional Body stream copy `[k1, bodyEnd)` -> `part_body.<mid>`, optional
      Tail re-encode `[k2, tEnd)` -> `part_tail.<mid>`, plus concat step
      (`manifest.txt`). Use `<tmpdir>` placeholder consistently so runner and
      `formatPlanForStdout` substitute it cleanly.
  - Codec & intermediate container matrix (`h264`/`libx264`, `hevc`/`libx265`,
    `vp9`/`libvpx-vp9`, `av1`/`libsvtav1`, fallback `libx264` + warning; `.ts`
    for h264/hevc when audio is TS-compatible, `.mkv` otherwise).
  - Map `-map 0:v:0` and `-map 0:a?` (when audio exists); match audio encoders
    (`aac`, `libopus`, `libmp3lame`, `flac`, `pcm_*`, `-ar`, `-ac`).
  - Add `-movflags +faststart` for `.mp4`/`.m4v`/`.mov`/`.m4a`.
- `shellQuote(string arg)` and `formatPlanForStdout(in SmartCutPlan plan)`:
  - Single-step -> single POSIX shell-quoted command.
  - Multi-step -> `tmpdir=$(mktemp -d ...)`, steps,
    `cat <<'EOF' > "$tmpdir/manifest.txt"`, concat `ffmpeg`, `rm -rf "$tmpdir"`.
- Unit tests covering filename formatting & collisions, Scenario B/C/A (2-part
  & 3-part), h264/hevc/vp9/av1/fallback codecs, `.ts`/`.mkv` switching,
  audio-only, `-movflags +faststart`, and shell quoting.

### 2. `source/yvidtrim/smartcut/runner.d`
- Types:
  - `enum ExportStatus { idle, running, succeeded, failed, cancelled }`
  - `struct ParsedProgress` (`hasTime`, `timeUs`, `frame`, `fps`, `speed`).
  - `struct ExportSnapshot`: `status`, `overallProgress` (`[0.0 .. 1.0]`),
    `stepIndex`, `stepCount`, `stepDescription`, `progressText`, `outputPath`,
    `exitCode`, `errorMessage`, `string[] newLines`.
- `ParsedProgress parseFfmpegProgressLine(string line)`:
  - Parses `time=HH:MM:SS.xx` / `out_time_us=...`, `frame=`, `fps=`, `speed=`.
- `final class ExportEventQueue`:
  - Mutex-protected line delta + snapshot state + coalesced `wakePending` flag
    invoking `void delegate() nothrow onWake`.
  - `ExportSnapshot drain()` resets `newLines` and `wakePending`.
- `final class ExportRunner`:
  - Runs `SmartCutPlan` steps sequentially on a daemon `Thread`.
  - Creates real unique temp dir when `plan.tempDirName.length > 0`, writes
    `manifest.txt`, cleans up temp dir in `scope(exit)`.
  - Substitutes `<tmpdir>` token in step args with the created temp dir.
  - Executes each step via `std.process.pipeProcess(argv, Redirect.stdout |
    Redirect.stderrToStdout)` (direct argv, no shell).
  - Reads stdout byte chunks incrementally splitting on `\r` and `\n`, computes
    step progress and weighted overall progress across steps.
  - Handles `ProcessException` / non-zero exit cleanly.
  - `requestCancel()` sets atomic cancel flag and calls `kill(pid)` on active
    child process; sets `ExportStatus.cancelled`.
  - `waitForCompletion()` joins worker thread safely on shutdown.
- Unit tests:
  - `parseFfmpegProgressLine` (`time=`, `out_time_us=`, malformed lines).
  - Weighted progress across multi-step plans.
  - Running a short test command (e.g. `sh -c ...` or `true`/`false`? Prefer
    D-generated or `/bin/sh` / `ffmpeg -version` / `sleep` test steps to verify
    streaming output, success, non-zero failure, cancellation, and cleanup).

### 3. Build Wiring
- Add `'source/yvidtrim/smartcut/planner.d'` and
  `'source/yvidtrim/smartcut/runner.d'` to `yvidtrim_lib_src` in `meson.build`.

## Verification
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
