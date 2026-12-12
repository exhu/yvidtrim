---
name: prepare-release
description: >-
  Prepare a new yvidtrim release: verify the version in VERSION has not
  been released yet (checking git tags vX.X.X and CHANGELOG.md), update
  CHANGELOG.md with meaningful changes for that version, build a release
  optimized yvidtrim binary with DUB (and release C libs via Meson), ask the
  user to manually test and approve committing, then commit and create the
  vX.X.X git tag. Use when the user asks to prepare, cut, or tag a release.
---

# Prepare Release (`prepare-release`)

Follow these steps in order. Do not commit or create a git tag until the user
has manually tested the release build and explicitly approved committing.

## 1. Verify Version Uniqueness

1. Read `VERSION` at the repository root and extract `<X.Y.Z>`.
2. Check existing version tags:
   ```bash
   git tag -l 'v*' --sort=-v:refname
   ```
   Confirm `v<X.Y.Z>` does not already exist, and note the latest previous
   release tag (`<prev_tag>`).
3. Read `CHANGELOG.md` and confirm no `## [<X.Y.Z>]` section already exists.
4. If `v<X.Y.Z>` already exists as a git tag or `## [<X.Y.Z>]` is already in
   `CHANGELOG.md`, stop immediately and inform the user so they can bump
   `VERSION` (or confirm the intended next version) first.
5. Check `git status --short` to note any existing uncommitted changes.

## 2. Update `CHANGELOG.md`

1. Review commits since the previous release tag:
   ```bash
   git log <prev_tag>..HEAD --oneline
   ```
   Inspect commit details or diffs as needed to understand user-visible and
   notable library/CLI changes.
2. Update `CHANGELOG.md` following Keep a Changelog 1.1.0 and 80-column line
   wrapping:
   - Keep `## [Unreleased]` at the top (do not put the new release notes inside
     `Unreleased`; move any unreleased items into the new version section if
     applicable).
   - Add `## [<X.Y.Z>] - YYYY-MM-DD` (today's date) immediately below
     `## [Unreleased]`.
   - Group meaningful changes under `### Added`, `### Changed`, `### Fixed`,
     `### Removed`, etc. (omit empty subsections). Summarize notable changes
     concisely instead of copying raw commit messages.
3. Verify line lengths on `CHANGELOG.md`:
   ```bash
   rdmd .agents/skills/check/scripts/check_line_length.d CHANGELOG.md
   ```

## 3. Build Release-Optimized `yvidtrim`

1. Build `yvidtrim` with DUB in release mode (`preGenerateCommands` builds
   `_clibs/` in release mode automatically and regenerates build info):
   ```bash
   dub build --compiler=ldc2 --build=release
   ```
2. Run a quick smoke check to confirm the embedded version string matches
   `<X.Y.Z>`:
   ```bash
   ./_build/yvidtrim --version
   ```
   (Note: `-dirty` is expected until the release changes are committed; the
   binary is rebuilt after the commit in step 5.)

## 4. Request Manual Testing and Commit Approval

Present a concise summary to the user:
- Target release version (`v<X.Y.Z>`) and previous release (`<prev_tag>`).
- Summary of the new `CHANGELOG.md` entries.
- Path to the release binary (`_build/yvidtrim`) and how to run it for manual
  verification (e.g., `./_build/yvidtrim <media-file>`).

Ask the user:
1. To test `_build/yvidtrim` manually and confirm whether everything is OK.
2. Whether you are allowed to commit the changes and tag `v<X.Y.Z>`.

Stop and wait for the user's response.

## 5. Commit and Tag (Only After User Approval)

Once the user confirms everything is OK and approves committing:

1. Check `git status --short` and `git diff --stat` to confirm only intended
   release files (such as `CHANGELOG.md`, and `VERSION` if modified) will
   be committed. Never stage build directories or unrelated untracked files.
2. Stage the release files and create the commit:
   ```bash
   git add CHANGELOG.md
   git commit -m "version <X.Y.Z>"
   ```
   (Include `VERSION` or other approved files in `git add` if they were
   modified for the release.)
3. Create the version tag from `VERSION`:
   ```bash
   git tag v<X.Y.Z>
   ```
   Do not push the commit or tag to any remote unless the user explicitly asks.
4. Rebuild the release binary as the final step so its embedded version
   banner carries the committed hash (`tools/gen_build_info.d` re-runs
   `git describe` on every build):
   ```bash
   dub build --compiler=ldc2 --build=release
   ./_build/yvidtrim --version
   ```
   Confirm the output shows `<X.Y.Z>` with the new commit's short hash and
   **no** `-dirty` suffix. If it is still `-dirty`, check `git status --short`
   for leftover tracked changes and report them to the user.

## 6. Report Completion

Inform the user of everything that was done:
- Files committed, commit hash, and commit message.
- Git tag created (`v<X.Y.Z>`).
- Location of the rebuilt release binary (`_build/yvidtrim`), its
  `--version` output (clean, matching the commit hash), and a reminder that
  the commit and tag are local (not pushed) unless pushing was requested.
