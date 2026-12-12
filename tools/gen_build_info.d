#!/usr/bin/env rdmd
/**
 * Generates `_build/generated/yvidtrim_build_version.d` and
 * `_build/generated/yvidtrim_build_date.d` from `VERSION`, `git describe`,
 * and current UTC date. Only rewrites files when contents change.
 */
module gen_build_info;

import std.datetime.systime : Clock;
import std.datetime.timezone : UTC;
import std.file : exists, mkdirRecurse, readText, write;
import std.path : absolutePath, buildPath, dirName;
import std.process : execute;
import std.stdio : stderr;
import std.string : strip;

int main() {
  const string repoRoot = dirName(dirName(absolutePath(__FILE_FULL_PATH__)));
  const string versionFile = buildPath(repoRoot, "VERSION");
  if (!exists(versionFile)) {
    stderr.writeln("Error: VERSION file not found at ", versionFile);
    return 1;
  }

  const string semver = readText(versionFile).strip();
  const string vcsTag = queryVcsTag(repoRoot);
  const string buildDate = queryUtcDate();

  const string genDir = buildPath(repoRoot, "_build", "generated");
  writeIfChanged(
    buildPath(genDir, "yvidtrim_build_version.d"),
    makeVersionSource(semver, vcsTag),
  );
  writeIfChanged(
    buildPath(genDir, "yvidtrim_build_date.d"),
    makeDateSource(buildDate),
  );
  return 0;
}

private:

string queryVcsTag(string repoRoot) {
  auto res = execute([
    "git", "-C", repoRoot, "describe", "--always", "--dirty",
    "--exclude", "*", "--abbrev=7",
  ]);
  if (res.status == 0) {
    const string tag = res.output.strip();
    if (tag.length > 0) {
      return tag;
    }
  }
  return "unknown";
}

string queryUtcDate() {
  import std.format : format;

  const auto now = Clock.currTime(UTC());
  return format("%04d-%02d-%02d", now.year, cast(int) now.month, now.day);
}

string makeVersionSource(string semver, string vcsTag) {
  import std.format : format;

  return format(
    "/// Generated build-time version constants (do not edit).\n"
    ~ "module yvidtrim_build_version;\n\n"
    ~ "enum string buildSemver = \"%s\";\n"
    ~ "enum string buildVcsTag = \"%s\";\n",
    semver,
    vcsTag,
  );
}

string makeDateSource(string buildDate) {
  import std.format : format;

  return format(
    "/// Generated build date (do not edit).\n"
    ~ "module yvidtrim_build_date;\n\n"
    ~ "enum string buildDate = \"%s\";\n",
    buildDate,
  );
}

void writeIfChanged(string path, string content) {
  if (exists(path) && readText(path) == content) {
    return;
  }
  mkdirRecurse(dirName(path));
  write(path, content);
}
