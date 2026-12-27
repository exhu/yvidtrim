---
name: build-and-test
description: >-
  The preferred way to build, test, and verify yvidtrim and yguilib
  (run_verify.d --checks: static checks, Meson C-library build/tests in
  _clibs/, and DUB/LDC2 D builds/tests in _build/), plus built binary smoke
  runs (--run), release benchmark runs (--bench), reconfigure, target
  selection, and failure log extraction.
---

# Build and Test Runner

This skill provides a standardized tool to compile and test `yvidtrim` and
`yguilib` according to [AGENTS.md](../../../AGENTS.md). Prefer it over raw
chained build/test commands; use `--checks` for standard verification.

## Core Script

The build-and-test runner is implemented in D and executed via `rdmd`:

```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d [options]
```

## Features

- **Sequential Pipeline**: Builds C wrapper libraries into `_clibs/` via
  `tools/build_clibs.d` (Meson + Ninja), builds D targets (`yvidtrim`,
  `guidemo`, `helloworld`) into `_build/` via `dub build --compiler=ldc2`,
  and runs `meson test -C _clibs` plus all DUB test suites (`glad2gles31d`,
  `yguilib`, `helloworld`, `yvidtrim`, `guidemo`) under `timeout`.
- **Targeted Testing**: `--test <name>` runs a single D suite (`yguilib`,
  `yvidtrim`, `guidemo`, `helloworld`, `glad2gles31d`, or their `*_test`
  aliases) or forwards `<name>` to `meson test -C _clibs` for C wrapper tests.
- **Offscreen Tests**: C and D tests run with `SDL_VIDEODRIVER=offscreen`
  (reported in the output), since test windows on the live desktop have
  crashed KWin. An already set `SDL_VIDEODRIVER` wins. `--run` and
  `--bench` are not affected.
- **Built Binary Smoke Runs**: `--run <path>` executes `_build/<path>` under
  `timeout` (default `30`s), forwarding `--run-arg` and trailing `-- <args...>`,
  and checks `--expect-exit` (default `0`).
- **Benchmark Mode**: Builds `yguilib:<name>` with `--build=release` (and
  release C libs) into `_build/<name>` and executes it under `timeout`
  (default `120`s) with repeatable runs (`--bench-runs`).
- **Failure Diagnostics**: Automatically prints the tail of
  `_clibs/meson-logs/testlog.txt` when a C wrapper test fails.
- **Static Checks**: `--checks` runs `run_checks.d` (line length, codestyle,
  null safety, boundaries, assets) before the build. `--checks-only` runs
  checkers and skips build/tests.

## CLI Usage

### Build and Run All Tests
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d
```

### Static Checks, Then Build and Test (Standard Verification)
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks

# Full-repo style scan + widget audit + keep-going checks
rdmd .agents/skills/build-and-test/scripts/run_verify.d \
  --checks --style-all --audit-widgets --keep-going
```

### Static Checks Only
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks-only
```

### Build a Specific D App Target
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d \
  --build-only --target helloworld
```

### Run a Specific Test Suite
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --test yguilib
rdmd .agents/skills/build-and-test/scripts/run_verify.d \
  --test yvidtrim_ffmpeg --verbose
```

### Run a Built Binary (CLI Smoke Tests)
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d \
  --run yvidtrim --test-only -- --version

rdmd .agents/skills/build-and-test/scripts/run_verify.d \
  --run yvidtrim --test-only --expect-exit 1 -- -d /nonexistent clip.mp4
```

### Build and Run a Benchmark
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d \
  --bench textbench --bench-arg batch --bench-runs 2
```

### Full Reconfigure, Clean, and Rebuild
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --reconfigure --clean
```

## Options

- `--compiler <name>`: D compiler for DUB (default: `ldc2`).
- `--reconfigure`: Reconfigure Meson `_clibs` build directory.
- `--build-only`: Build C libs and D targets without running tests/benchmark.
- `--test-only`: Run tests or target without rebuilding.
- `--verbose`: Run C tests in verbose mode (`-v`).
- `--clean`: Clean `_clibs` and force DUB rebuild.
- `--checks`: Run static checkers before build and tests.
- `--checks-only`: Run static checkers only; skip build and tests.
- `--style-all`: Pass `--all` to `check_style.d` during `--checks`.
- `--audit-widgets`: Include `gui_widget.d --audit` in `--checks`.
- `--keep-going`: Run all static checkers instead of stopping early.
- `--test <name>`: Run a specific C or D test suite.
- `--target <name>`: Build only a specific D app target (`yvidtrim`, `guidemo`,
  `helloworld`; leading `:` is ignored).
- `--timeout <sec>`: Timeout in seconds (default: `300` tests, `120` bench,
  `30` run).
- `--run <path>`: Build and run binary under `_build/<path>`.
- `--run-arg <arg>`: Argument passed to `--run` binary (repeatable; or after
  `--`).
- `--expect-exit <N>`: Expected exit code for `--run` binary (default: `0`).
- `--bench <name>`: Build (release) and run benchmark under `_build/<name>`.
- `--bench-arg <arg>`: Argument passed to benchmark (repeatable).
- `--bench-runs <N>`: Number of sequential benchmark runs (default: `1`).
- `-h`, `--help`: Display help and options.

## Adding Unit Tests

- DUB automatically discovers `.d` modules under each package's `sourcePaths`
  and supplies `-main` when running `dub test`.
- Never define `version (unittest) void main() {}` in any module (enforced by
  `check_boundaries.d` rule 10).
- Place modules with `unittest` blocks inside a DUB-tested package tree
  (`source/yvidtrim/`, `source/guidemo/`, `yguilib/source/`, or
  `yguilib/examples/helloworld/`), enforced by `check_boundaries.d` rule 9.
