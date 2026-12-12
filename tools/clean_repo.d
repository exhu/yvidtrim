#!/usr/bin/env rdmd
/**
 * Removes repository build artifacts (`_build`, `_clibs`, `_bench`,
 * `_release`, and local `.dub` caches) and runs `dub clean` for each
 * package in the repository.
 */
module clean_repo;

import std.file : exists, isDir, remove, rmdirRecurse;
import std.getopt : defaultGetoptPrinter, getopt, GetoptResult;
import std.path : absolutePath, buildPath, dirName;
import std.process : spawnProcess, wait;
import std.stdio : stderr, stdin, stdout, writefln, writeln;

int main(string[] args) {
  bool optDryRun = false;

  GetoptResult helpInfo;
  try {
    helpInfo = getopt(
      args,
      "n|dry-run", "Show what would be removed without deleting anything",
      &optDryRun,
    );
  } catch (Exception e) {
    stderr.writeln("Error: ", e.msg);
    return 1;
  }

  if (helpInfo.helpWanted) {
    printHelp(helpInfo);
    return 0;
  }

  if (args.length > 1) {
    stderr.writefln("Error: unexpected argument '%s'.", args[1]);
    return 1;
  }

  const string repoRoot = dirName(dirName(absolutePath(__FILE_FULL_PATH__)));
  const int dubRes = cleanDubPackages(repoRoot, optDryRun);
  if (dubRes != 0) {
    return dubRes;
  }

  return cleanArtifactDirs(repoRoot, optDryRun);
}

private:

immutable string[] artifactDirs = [
  "_build",
  "_clibs",
  "_bench",
  "_release",
  ".dub",
  "yguilib/.dub",
  "subprojects/glad2gles31d/.dub",
];

immutable string[] dubPackages = [
  ".",
  "yguilib",
  "subprojects/glad2gles31d",
];

void printHelp(GetoptResult helpInfo) {
  defaultGetoptPrinter(
    "Usage: rdmd tools/clean_repo.d [options]\n"
    ~ "Removes local build artifacts (_build, _clibs, _bench, _release,\n"
    ~ ".dub caches) and runs `dub clean` for yvidtrim, yguilib, and\n"
    ~ "subprojects/glad2gles31d.\n\n"
    ~ "Options:",
    helpInfo.options,
  );
}

int cleanDubPackages(string repoRoot, bool dryRun) {
  foreach (relPkg; dubPackages) {
    const string pkgPath = relPkg == "."
      ? repoRoot
      : buildPath(repoRoot, relPkg);
    if (!exists(pkgPath)) {
      continue;
    }

    string[] cmd = ["dub", "clean", "--root=" ~ pkgPath];
    if (dryRun) {
      cmd ~= "--annotate";
      writefln("[dry-run] dub clean --root=%s", relPkg);
    } else {
      writefln("Cleaning DUB cache: %s", relPkg);
    }

    const int res = runCmd(cmd);
    if (res != 0) {
      stderr.writefln("Error: dub clean failed for '%s'.", relPkg);
      return res;
    }
  }
  return 0;
}

int cleanArtifactDirs(string repoRoot, bool dryRun) {
  size_t foundCount = 0;

  foreach (relPath; artifactDirs) {
    const string fullPath = buildPath(repoRoot, relPath);
    if (!exists(fullPath)) {
      continue;
    }

    foundCount++;
    if (dryRun) {
      writefln("[dry-run] Would remove: %s", relPath);
      continue;
    }

    writefln("Removing: %s", relPath);
    try {
      if (isDir(fullPath)) {
        rmdirRecurse(fullPath);
      } else {
        remove(fullPath);
      }
    } catch (Exception e) {
      stderr.writefln("Error: failed to remove '%s': %s", relPath, e.msg);
      return 1;
    }
  }

  if (foundCount == 0) {
    writeln("No local build artifact directories found.");
  }
  return 0;
}

int runCmd(string[] cmd) {
  auto pid = spawnProcess(cmd, stdin, stdout, stderr);
  return wait(pid);
}
