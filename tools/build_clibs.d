#!/usr/bin/env rdmd
/**
 * Builds the Meson C wrapper libraries in `_clibs/` and writes linker
 * response files (`.rsp`) combining the static `.a` archives with
 * `pkg-config --libs` flags for DUB.
 */
module build_clibs;

import std.file : exists, mkdirRecurse, readText, write;
import std.getopt : defaultGetoptPrinter, getopt, GetoptResult;
import std.path : absolutePath, buildPath, dirName;
import std.process : environment, execute, spawnProcess, wait;
import std.stdio : stderr, stdin, stdout, writefln, writeln;
import std.string : join, split, startsWith, strip;

int main(string[] args) {
  string optBuildType = null;
  bool optReconfigure = false;
  bool optClean = false;

  GetoptResult helpInfo;
  try {
    helpInfo = getopt(
      args,
      "buildtype", "Meson buildtype: debug or release", &optBuildType,
      "reconfigure", "Force Meson reconfigure of _clibs", &optReconfigure,
      "clean", "Run ninja clean before building", &optClean,
    );
  } catch (Exception e) {
    stderr.writeln("Error: ", e.msg);
    return 1;
  }

  if (helpInfo.helpWanted) {
    defaultGetoptPrinter(
      "Usage: rdmd tools/build_clibs.d [options]\n"
      ~ "Builds C wrapper libraries via Meson into _clibs/ and writes .rsp "
      ~ "linker flag files.\n\nOptions:",
      helpInfo.options,
    );
    return 0;
  }

  const string buildType = resolveBuildType(optBuildType);
  if (buildType != "debug" && buildType != "release") {
    stderr.writefln("Error: invalid --buildtype '%s' (use debug or release).",
      buildType);
    return 1;
  }

  const string repoRoot = dirName(dirName(absolutePath(__FILE_FULL_PATH__)));
  const string clibsDir = buildPath(repoRoot, "_clibs");

  const int mesonRes = ensureMesonConfigured(
    repoRoot, clibsDir, buildType, optReconfigure
  );
  if (mesonRes != 0) {
    return mesonRes;
  }

  if (optClean) {
    const int cleanRes = runCmd(["ninja", "-C", clibsDir, "clean"]);
    if (cleanRes != 0) {
      stderr.writeln("Ninja clean failed for _clibs.");
      return cleanRes;
    }
  }

  const int buildRes = runCmd(["ninja", "-C", clibsDir]);
  if (buildRes != 0) {
    stderr.writeln("Ninja build failed for _clibs.");
    return buildRes;
  }

  return writeAllResponseFiles(clibsDir);
}

private:

string resolveBuildType(string explicitType) {
  if (explicitType.length > 0) {
    return explicitType;
  }
  const string dubType = environment.get("DUB_BUILD_TYPE", "");
  if (dubType.startsWith("release")) {
    return "release";
  }
  return "debug";
}

int runCmd(string[] cmd) {
  auto pid = spawnProcess(cmd, stdin, stdout, stderr);
  return wait(pid);
}

int ensureMesonConfigured(
  string repoRoot,
  string clibsDir,
  string buildType,
  bool forceReconfigure
) {
  const string ninjaFile = buildPath(clibsDir, "build.ninja");
  const string markerFile = buildPath(clibsDir, ".buildtype");
  const string prevType = exists(markerFile)
    ? readText(markerFile).strip()
    : "";

  if (!exists(ninjaFile)) {
    const int res = runCmd([
      "meson", "setup", clibsDir, repoRoot, "--buildtype=" ~ buildType,
    ]);
    if (res != 0) {
      stderr.writeln("Meson setup failed for _clibs.");
      return res;
    }
    writeIfChanged(markerFile, buildType ~ "\n");
    return 0;
  }

  if (forceReconfigure || prevType != buildType) {
    const int res = runCmd([
      "meson", "setup", clibsDir, repoRoot, "--reconfigure",
      "--buildtype=" ~ buildType,
    ]);
    if (res != 0) {
      stderr.writeln("Meson reconfigure failed for _clibs.");
      return res;
    }
    writeIfChanged(markerFile, buildType ~ "\n");
  }
  return 0;
}

int writeAllResponseFiles(string clibsDir) {
  const string gladArc = buildPath(
    clibsDir, "subprojects", "glad2gles31", "libglad.a"
  );
  string[] gladFlags = [gladArc] ~ pkgConfigLibs(["egl"], true);
  writeIfChanged(
    buildPath(clibsDir, "glad2gles31.rsp"), formatRsp(gladFlags)
  );

  const string yguilibClibs = buildPath(clibsDir, "yguilib", "yguilib-clibs");
  string[] yguilibPkgs = ["sdl3", "sdl3-ttf", "sdl3-image"];
  string[] yguilibSys = pkgConfigLibs(yguilibPkgs, false);
  if (yguilibSys is null) {
    return 1;
  }
  string[] yguilibFlags = [
    buildPath(yguilibClibs, "libyguilib_sdl3.a"),
    buildPath(yguilibClibs, "libyguilib_sdl3_ttf.a"),
    buildPath(yguilibClibs, "libyguilib_sdl3_image.a"),
    buildPath(yguilibClibs, "libyguilib_fontconfig.a"),
  ] ~ yguilibSys ~ pkgConfigLibs(["fontconfig"], true);
  writeIfChanged(
    buildPath(clibsDir, "yguilib_clibs.rsp"), formatRsp(yguilibFlags)
  );

  const string yvidtrimClibs = buildPath(clibsDir, "yvidtrim-clibs");
  string[] yvidtrimPkgs = [
    "sdl3", "libavformat", "libavcodec", "libavutil",
    "libswresample", "libswscale",
  ];
  string[] yvidtrimSys = pkgConfigLibs(yvidtrimPkgs, false);
  if (yvidtrimSys is null) {
    return 1;
  }
  string[] yvidtrimFlags = [
    buildPath(yvidtrimClibs, "libyvidtrim_sdl3.a"),
    buildPath(yvidtrimClibs, "libyvidtrim_ffmpeg.a"),
  ] ~ yvidtrimSys ~ ["-lm"];
  writeIfChanged(
    buildPath(clibsDir, "yvidtrim_clibs.rsp"), formatRsp(yvidtrimFlags)
  );

  return 0;
}

string[] pkgConfigLibs(string[] pkgs, bool optional) {
  auto res = execute(["pkg-config", "--libs"] ~ pkgs);
  if (res.status != 0) {
    if (optional) {
      return [];
    }
    stderr.writefln("Error: pkg-config --libs %-(%s %) failed: %s",
      pkgs, res.output.strip());
    return null;
  }
  return res.output.strip().split();
}

string formatRsp(string[] flags) {
  return flags.join("\n") ~ "\n";
}

void writeIfChanged(string path, string content) {
  if (exists(path) && readText(path) == content) {
    return;
  }
  mkdirRecurse(dirName(path));
  write(path, content);
}
