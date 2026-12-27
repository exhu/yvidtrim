# yvidtrim performance: `uisystem-pipeline-simplification` vs `main`

Date: 2026-12-27. Compared: `main` at 6507197 and the branch at a8c3ced
(32 commits ahead), playing `sampleav14k.webm` (3840x2160 AV1, 29.97 fps,
Opus audio, 2.57 s, looped).

## Conclusion

No measurable change in memory, frame/update counts or total CPU usage.
The one repeatable difference is the `preLayout` pass: about 0.010 ms on
`main`, 0.043 ms on the branch during playback. At 31 passes per second
that is about 1 ms of CPU per second (0.1% of a core), too small to show up
in total CPU usage.

The branch is performance-neutral here. It is not a speed-up either: this
scenario gives selective model wakeups little to save.

## Results

CPU is in percent of one core. Values are the mean of 5 runs per build, with
the standard deviation after "±", unless noted.

### CPU usage

| Phase                  | main, all threads | branch      | main thread: main | branch      |
|------------------------|-------------------|-------------|-------------------|-------------|
| Start-up (first 1.5 s) | 13.3 ± 1.1        | 13.7 ± 1.1  | 6.6 ± 1.1         | 6.9 ± 0.8   |
| Looped playback        | 33.4 ± 1.8        | 33.2 ± 2.1  | 8.0 ± 0.3         | 7.8 ± 0.3   |
| Pointer sweep, paused  | 4.0 ± 1.5         | 4.0 ± 1.9   | 3.1 ± 1.2         | 3.1 ± 1.5   |
| Frame stepping, 10/s   | 46.2 ± 9.5        | 43.3 ± 8.3  | 1.29 ± 0.08       | 1.32 ± 0.09 |
| Idle, paused (note)    | 0.58              | 0.57        | 0.41              | 0.40        |

Note: idle comes from a separate check, 2 processes per build and 4 samples of
5 s each. The 2.5 s idle phase of the main runs was too noisy to use: it put
the branch 1.2 points higher, while the idle phase at the end of the same runs
put it 2.2 points lower.

Time to the first buffer swap: 71-75 ms on `main`, 73-81 ms on the branch.

### Updates

| Counter                         | main     | branch   |
|---------------------------------|----------|----------|
| Playback: frames per second     | 30.8     | 30.8     |
| Playback: event waits per second| 102.3    | 102.3    |
| Playback: layouts per second    | 30.9     | 30.9     |
| Playback: draw calls per frame  | 171      | 171      |
| Playback: clip changes per frame| 96       | 96       |
| Stepping: frames per second     | 29.4     | 29.4     |
| Stepping: layouts per second    | 9.9      | 9.8      |
| Pointer sweep: event waits/s    | 123.0    | 122.9    |
| Pointer sweep: frames           | 0        | 0        |
| Idle: event waits and frames    | 0        | 0        |
| No-op updates                   | 0        | 0        |

- Every layout during playback changed no rect, on both builds. Playback
  lays out about once per frame for nothing; this predates the branch.
- The pointer sweep renders nothing because the transport buttons have no
  hover colors. It measures event dispatch and hit-testing only.

CPU time per pass, mean of 3 telemetry runs per build:

| Pass                 | main     | branch   |
|----------------------|----------|----------|
| Playback: render     | 2.57 ms  | 2.53 ms  |
| Playback: layout     | 0.036 ms | 0.035 ms |
| Playback: preLayout  | 0.010 ms | 0.043 ms |
| Stepping: render     | 0.39 ms  | 0.41 ms  |
| Stepping: layout     | 0.040 ms | 0.043 ms |
| Stepping: preLayout  | 0.023 ms | 0.032 ms |

`preLayout` was slower on the branch in every run, with no overlap between
the builds in either phase.

### Memory (MiB)

| Metric                              | main       | branch     |
|-------------------------------------|------------|------------|
| RSS after start-up                  | 225.4 ± 0.1| 225.6 ± 0.1|
| RSS at the end of playback          | 288 ± 10   | 281 ± 18   |
| Peak RSS                            | 308 ± 12   | 297 ± 9    |
| Peak GC heap in use (3 runs)        | 1.4        | 1.4-1.5    |
| Peak GC heap reserved (3 runs)      | 12         | 12         |
| Peak non-GC heap (3 runs)           | 112-113    | 113        |
| Peak texture memory (3 runs)        | 13         | 13         |
| Release binary size                 | 4.39       | 4.47 (+1.7%)|

The lower peak RSS on the branch is not a proven gain. RSS moves in steps of
about 12 MiB, the size of one 4K 4:2:0 frame, so it probably depends on how
many decoded frames are alive at that moment. The heap peaks are equal.

## The `preLayout` difference

Likely cause, from reading the diff (not confirmed with a profiler):

- `SwitcherSystem` and `TextEditSystem` no longer have an `update` phase.
  Their `preLayout` now also subscribes widgets to the `ModelStore`:
  `watchWidget()` runs for each switcher and text edit it visits, every
  pass, and does a slot lookup and `addUnique()` even when the widget is
  already watched.
- Model version checks in `preLayout` go through `ModelReader.changed()`
  instead of `ModelTracker.update()`.

Part of this may be work moved from the old `update` phase, which has no
timer, so the net cost may be below 0.03 ms per pass. It is not worth
optimizing for `yvidtrim`. For UIs with many more switchers or text edits,
subscribing only when the widget is first seen would be the place to start.

## Method

- Both commits were built in separate clones with
  `dub build --compiler=ldc2 --build=release` (LDC 1.42.0, release C
  libraries). CPU, RSS and event counts come from these plain builds.
- Pass timings, draw calls, layouts and heap peaks come from extra release
  builds with `--d-version=FrameTelemetry --d-version=MemTelemetry`.
- An `LD_PRELOAD` library, the same for both builds, pushed SDL key and mouse
  events on a fixed schedule. It counted `SDL_GL_SwapWindow` and
  `SDL_WaitEvent*` calls and read `getrusage`, the main thread's CPU clock
  and `/proc/self/smaps_rollup` at the phase boundaries. The app source was
  not changed.
- Schedule: start 1.5 s, idle 2.5 s, looped playback 6 s, pointer sweep 3 s
  (125 events/s), 40 frame steps in 4 s, idle 1.5 s. The first telemetry run
  of each build used a longer version of it.
- Runs were sequential, and the 5 pairs alternated which build went first.
- Machine: AMD Ryzen AI 7 350, Radeon 860M, `powersave` governor, VAAPI
  decoding. Window 1280x800, UI scale 100%, `lightContrast` theme.

## Limits

- Runs used `SDL_VIDEODRIVER=offscreen`, since GL test windows have crashed
  KWin on this machine, and a dummy audio device. Compositor cost, real vsync
  pacing and real audio output are not covered.
- The desktop was in use (load average 3-4), so CPU differences below about
  2 points in playback, or 10 or more in frame stepping, would not be visible.
- GPU time and power were not measured.
- Dialogs, text editing, export and long files were not measured. Selective
  wakeups are more likely to matter with dialogs and text editing.
