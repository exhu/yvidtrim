# Phase 01: Build date + repo URL in help popup and `--version`

Read `AGENTS.md` and `codestyle.md` first and follow them (Meson/Ninja only,
80-col lines, skill scripts for search/verify, keep existing comments).

## Goal
The help popup (bottom of the shortcuts text) and `yvidtrim --version` show:
```
yvidtrim 0.7.0+abc1234 - 2026-12-05
https://github.com/exhu/yvidtrim
```
Date = UTC build date. The Media Info popup (`app.d:147`,
`controller.d:680`) keeps using `yvidtrimVersionBanner()` unchanged.

## Steps
1. Add `source/yvidtrim/build_date.d.in`:
   ```d
   /// Generated build date (do not edit).
   module yvidtrim_build_date;

   enum string buildDate = "@BUILD_DATE@";
   ```
   In `meson.build`, after the existing `build_version_d = vcs_tag(...)`
   (about lines 20-27), add:
   ```
   build_date_d = vcs_tag(
     input : 'source/yvidtrim/build_date.d.in',
     output : 'yvidtrim_build_date.d',
     command : ['date', '-u', '+%Y-%m-%d'],
     replace_string : '@BUILD_DATE@',
     fallback : 'unknown',
   )
   ```
   Add `build_date_d` wherever `build_version_d` is listed (the yvidtrim
   executable sources and the test executable sources).
2. `source/yvidtrim/version_info.d` (follow the existing pattern there):
   - Add `static if (__traits(compiles, { import yvidtrim_build_date; }))`
     importing `buildDate`, else `enum string buildDate = "unknown";`.
   - `enum string yvidtrimRepoUrl = "https://github.com/exhu/yvidtrim";`
     (with a doc comment).
   - Pure `formatAboutText(string banner, string date, string url)` returns
     `banner ~ " - " ~ date ~ "\n" ~ url`; when date is empty or
     `"unknown"`, it returns `banner ~ "\n" ~ url`.
   - `yvidtrimBuildDate()` and `yvidtrimAboutText()` (the latter uses
     `yvidtrimVersionBanner()`, `yvidtrimBuildDate()`, `yvidtrimRepoUrl`).
   - Unittests: `formatAboutText` with a date, with `""`, with `"unknown"`;
     `yvidtrimAboutText()` contains the banner and the URL.
3. `source/yvidtrim/uitree/overlays.d`: in `helpShortcutsText()` replace the
   trailing `yvidtrimVersionBanner()` with `yvidtrimAboutText()`; fix the
   import. In its unittest (around line 660) keep the banner assert and add
   one for `yvidtrimRepoUrl`.
4. `source/yvidtrim/cli.d`: `--version` returns
   `exitOkResult(yvidtrimAboutText() ~ "\n")`; fix the import. Update the
   `--version` unittest (around lines 163-183) to expect the about text
   (banner and URL).
5. `ARCHITECTURE.md:17`: update the `version_info.d` comment to mention the
   build date and repo URL (keep the line within 80 cols). Add under
   `## [Unreleased]` in `CHANGELOG.md`:
   ```
   ### Added

   - Build date and GitHub URL in the `yvidtrim` help popup and `--version`
     output.
   ```
6. Remove the first bullet of `TODO.md` (and the blank line after it).

## Verification
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks` passes.
- `rdmd .agents/skills/build-and-test/scripts/run_verify.d --run yvidtrim -- --version`
  prints the two lines with today's UTC date.
- Do not commit.
