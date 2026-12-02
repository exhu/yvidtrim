# Changelog

All notable changes to this project will be documented in this file.

The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.0] - 2026-12-02

### Added

- Initial `yvidtrim` frame-accurate, keyboard-driven video trimmer in D.
- Independent `yguilib` retained-mode GUI library with OpenGL ES 2/3.1
  rendering, flexbox/anchor layout, widgets, scrollbars, `VirtList`, and
  tooltips.
- Private C wrappers (`yvidtrim-clibs` and `yguilib-clibs`) for FFmpeg media
  probing/decoding, SDL3 windowing/audio, SDL3_ttf, and SDL3_image.
- J-K-L shuttle playback (up to +-32x, `K` + tap frame step, `K` + hold 0.5x
  slow motion), `[`/`]` and arrow frame stepping, Mark In/Out (`i`/`o`),
  loop toggle (`Shift+L`), and timeline scrubbing.
- GOP-boundary smart-cut export planner (`Enter` stdout command dump, `q`
  exit dump for unexported marks) and background export runner with progress
  and log overlay (`Ctrl+Enter`).
- Modal Help (`?`) and Media Information (`Ctrl+Alt+I`) overlays with
  embedded version banner.
- CLI flags `-o`/`--output`, `-y`/`--overwrite`, `-h`/`--help`, and
  `-V`/`--version` reporting `yvidtrim <semver>+<vcsTag>`.
