# Phase 01: Version Info, Build VCS Tag, CLI `-V`/`--version`, `CHANGELOG.md`

Read `codestyle.md` before writing code. Do NOT run `git commit` in this phase;
implement all changes, add unit tests, and run the verification commands below.

## Constraints
- Max 80 cols per line, 2-space indent, `<= 50` lines per function.
- No `out` params, no default param values, no overloaded functions, no
  `get`/`set` prefixes.
- Visibility order: `public:` then `protected:` then `private:`.
- Scope heavy `std.*` imports inside functions where practical.
- Every `.d` file with `unittest` blocks must appear in `meson.build`.

## Tasks

### 1. `source/yvidtrim/build_version.d.in` (new)
Create Meson `configure_file` + `vcs_tag` template:
```d
/// Generated build-time version constants (do not edit).
module yvidtrim_build_version;

package(yvidtrim):

enum string buildSemver = "@SEMVER@";
enum string buildVcsTag = "@VCS_TAG@";
```

### 2. `meson.build`
- Change `project('yvidtrim', ['d', 'c'], version : '0.1', ...)` to
  `version : '0.1.0'`.
- Generate `yvidtrim_build_version.d` via `configure_file` + `vcs_tag`:
  ```meson
  build_version_in = configure_file(
    input : 'source/yvidtrim/build_version.d.in',
    output : 'yvidtrim_build_version.d.in',
    configuration : {'SEMVER' : meson.project_version()},
  )
  build_version_d = vcs_tag(
    input : build_version_in,
    output : 'yvidtrim_build_version.d',
    command : [
      'git', 'describe', '--always', '--dirty', '--exclude', '*', '--abbrev=7',
    ],
    fallback : 'unknown',
  )
  ```
- Add `'source/yvidtrim/cli.d'` and `'source/yvidtrim/version_info.d'`
  (alphabetically) to `yvidtrim_lib_src`.
- Include `build_version_d` in BOTH `yvidtrim` (`yvidtrim_src +
  [build_version_d]`) and `yvidtrim_test_exe` (`yvidtrim_lib_src +
  [build_version_d] + files('source/yvidtrim/test_main.d')`).

### 3. `source/yvidtrim/version_info.d` (new)
- Conditionally import `yvidtrim_build_version`:
  `static if (__traits(compiles, { import yvidtrim_build_version; }))` import
  `buildSemver`, `buildVcsTag`; `else` define `private enum string buildSemver
  = "0.1.0";` and `private enum string buildVcsTag = "unknown";` for IDE/LSP.
- Public functions:
  - `string yvidtrimSemver()`
  - `string yvidtrimVcsTag()`
  - `string formatVersionString(string semver, string vcsTag)`: strips
    whitespace from both (`std.string : strip`); if trimmed `vcsTag` is empty
    or `"unknown"`, returns trimmed `semver`; else returns `semver ~ "+" ~
    vcsTag`.
  - `string yvidtrimVersion()` -> `formatVersionString(yvidtrimSemver(),
    yvidtrimVcsTag())`
  - `string yvidtrimVersionBanner()` -> `"yvidtrim " ~ yvidtrimVersion()`
- `unittest`:
  - Test clean hash (`"0.1.0"`, `"4d3da8c"` -> `"0.1.0+4d3da8c"`).
  - Test dirty hash (`"0.1.0"`, `"4d3da8c-dirty"` -> `"0.1.0+4d3da8c-dirty"`).
  - Test empty/`"unknown"` fallback (`"0.1.0"`) and whitespace trimming.
  - Assert `yvidtrimSemver() == "0.1.0"` and `yvidtrimVcsTag() != "unknown"` to
    verify Meson generated and linked `yvidtrim_build_version.d`.

### 4. `source/yvidtrim/cli.d` (new) & `source/yvidtrim/app.d`
- Extract CLI parsing from `app.d` into `yvidtrim.cli` so it has Meson
  unittest coverage.
- Types in `cli.d`:
  - `enum CliAction { run, exitOk, exitError }`
  - `struct CliOptions { string inputPath; string explicitOutput; bool
    overwrite; }`
  - `struct CliParseResult { CliAction action = CliAction.exitError; CliOptions
    options; string outputText; string errorText; int exitCode = 1; }`
- `CliParseResult parseCliArgs(const(string)[] rawArgs)`:
  - Copy `rawArgs.dup` for `std.getopt.getopt`.
  - Options: `"o|output"` (`"Output media file path"`), `"y|overwrite"`
    (`"Overwrite existing output file"`), `"V|version"` (`"Show version
    information"`), plus built-in `-h`/`--help`.
  - If `--version` / `-V`: return `CliAction.exitOk`, `exitCode = 0`,
    `outputText = yvidtrimVersionBanner() ~ "\n"` without requiring
    `<media-file>`.
  - If `--help` / `-h`: format options into `outputText` (using
    `std.array.Appender!string` + `defaultGetoptFormatter`) and return
    `CliAction.exitOk`, `exitCode = 0`.
  - On `GetOptException` or `args.length != 2 || args[1].length == 0`: return
    `CliAction.exitError`, `exitCode = 1`, `errorText`.
  - Otherwise set `options.inputPath = args[1]`, return `CliAction.run`,
    `exitCode = 0`.
- `unittest` in `cli.d`: test `--version`, `-V`, `--help`, `-o`, `-y`, valid
  single input, missing input, extra args, invalid flag.
- Update `source/yvidtrim/app.d` to call `parseCliArgs(args)`: print
  `res.outputText` to `stdout` or `res.errorText` to `stderr` and return
  `res.exitCode` when `res.action != CliAction.run`.

### 5. Popups & `CHANGELOG.md`
- In `source/yvidtrim/app.d` (`makeInitialModel`) and
  `source/yvidtrim/controller.d` (`ensureInfoTextPopulated`): append
  `"\n\n" ~ yvidtrimVersionBanner()` to `m.infoText`.
- In `source/yvidtrim/uitree/overlays.d` (`helpShortcutsText()`): append
  `"\n\n" ~ yvidtrimVersionBanner()` at the end, and assert in unittest that
  `helpShortcutsText()` contains `yvidtrimVersionBanner()`.
- Create `CHANGELOG.md` (80-col) using Keep a Changelog 1.1.0 + SemVer 2.0.0
  with `## [Unreleased]` and `## [0.1.0]` summarizing the initial working
  `yvidtrim` milestone.

## Verification
1. Run `rdmd .agents/skills/build-and-test/scripts/run_verify.d --reconfigure
   --checks`.
2. Smoke-test `./_build/yvidtrim --version` and `./_build/yvidtrim -V` (must
   print `yvidtrim 0.1.0+<hash>[-dirty]` and exit 0).
