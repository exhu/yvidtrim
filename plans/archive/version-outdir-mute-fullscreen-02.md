# Phase 02: CLI `-d`/`--output-dir` Option & `OutputPathRequest`

Read `codestyle.md` before writing code. Do NOT run `git commit` in this phase;
implement all changes, add unit tests, and run the verification commands below.

## Constraints
- Max 80 cols per line, 2-space indent, `<= 50` lines per function.
- Max 5 parameters per function (use fluent `OutputPathRequest`), no `out`
  params, no default param values, no overloaded functions, no `get`/`set`
  prefixes.

## Tasks

### 1. `source/yvidtrim/smartcut/planner.d`
- Add fluent `struct OutputPathRequest`:
  - Fields: `string inputPath; string explicitOutput; string outputDir; bool
    overwrite; long markInUs; long markOutUs;`
  - Fluent methods (`ref OutputPathRequest with...(...) return`):
    `withInputPath`, `withExplicitOutput`, `withOutputDir`, `withOverwrite`,
    `withMarkInUs`, `withMarkOutUs`.
- Replace `resolveOutputPathWithCheck` and `resolveOutputPath` signatures with:
  - `string resolveOutputPathWithCheck(in OutputPathRequest req, bool
    delegate(string) existsFn)`
  - `string resolveOutputPath(in OutputPathRequest req)`
- Resolution rules:
  - If `req.explicitOutput.length > 0`, return `req.explicitOutput`.
  - Otherwise `dir = req.outputDir.length > 0 ? req.outputDir :
    dirName(req.inputPath)`.
  - `bareDir = req.outputDir.length == 0 && dir == "." &&
    !startsWithDotSlash(req.inputPath)`.
  - `first = bareDir ? (baseStem ~ ext) : buildPath(dir, baseStem ~ ext)`.
  - If `req.overwrite || !existsFn(first)`, return `first`; else try `_2`, `_3`,
    ... checking `existsFn(candidate)`.
- Update `buildSmartCutPlan` and existing `planner.d` unit tests to use
  `OutputPathRequest`.
- Add unit tests in `planner.d` for `outputDir`: absolute dir, trailing slash,
  relative dir (must join with `buildPath`, not treat `.` as bare), collision
  `_2` inside `outputDir`, and `overwrite = true`.

### 2. `source/yvidtrim/cli.d`
- Add `enum DirCheckStatus { ok, notFound, notADir }`.
- Add `string outputDir;` to `CliOptions`.
- Add `"d|output-dir"`, `"Output directory for auto-named exports"`,
  `&opts.outputDir` to `getopt`.
- Add `CliParseResult parseCliArgsWithDirCheck(const(string)[] rawArgs,
  DirCheckStatus delegate(string) dirCheck)` and delegate `parseCliArgs` to it
  using `std.file.exists` and `std.file.isDir`.
- Validation rules (checked after `--help` / `--version` early exits):
  - If `opts.explicitOutput.length > 0 && opts.outputDir.length > 0`: return
    `CliAction.exitError`, `exitCode = 1`, `errorText = "Error: --output and " ~
    "--output-dir cannot be used together.\n"`.
  - If `opts.outputDir.length > 0`: check `dirCheck(opts.outputDir)`:
    - `notFound` -> `exitError` (`"Error: output directory '" ~ opts.outputDir
      ~ "' does not exist.\n"`).
    - `notADir` -> `exitError` (`"Error: output directory '" ~ opts.outputDir
      ~ "' is not a directory.\n"`).
- Add unit tests in `cli.d` for `-d` valid, `-d` missing, `-d` not a directory,
  `-d` + `-o` conflict, `-d` + `-y`, and `--version` ignoring missing dir/input.

### 3. `source/yvidtrim/app.d` & `source/yvidtrim/controller.d`
- In `MainControllerParams` (`controller.d`): add `string outputDir;` and
  `ref MainControllerParams withOutputDir(string v) return`.
- In `MainController`: store `string fOutputDir;` from `params.outputDir`.
- In `MainController.buildCurrentSmartCutPlan()`: pass `OutputPathRequest` with
  `.withOutputDir(fOutputDir)` to `resolveOutputPath`.
- In `source/yvidtrim/app.d` (`runPlayerApp`): pass
  `.withOutputDir(opts.outputDir)` on `MainControllerParams`.
- Add a unit test in `controller.d` verifying `formatExitDump()` emits an
  output path inside `outputDir`.

## Verification
1. Run `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks`.
2. Smoke-test:
   - `./_build/yvidtrim -d /nonexistent_yvidtrim_dir clip.mp4` exits 1 with
     stderr error.
   - `./_build/yvidtrim -d /tmp -o /tmp/a.mp4 clip.mp4` exits 1 with stderr
     error.
