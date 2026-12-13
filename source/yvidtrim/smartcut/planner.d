/**
 * GOP smart-cut planner, codec profile matcher, and POSIX shell formatter.
 */
module yvidtrim.smartcut.planner;

import std.array : Appender;
import yvidtrim.media.probe :
  ColorRange,
  formatTimestampMs,
  KeyframeIndex,
  MediaInfo,
  StreamInfo,
  StreamKind;

/// Single executable `ffmpeg` step in a `SmartCutPlan`.
struct SmartCutStep {
  string description;
  string[] argv;
  long durUs;
}

/// Complete smart-cut execution plan (single-step or multi-step concat).
struct SmartCutPlan {
  /// Execution strategy chosen by the planner.
  enum Mode {
    streamCopy,
    fullReencode,
    hybridSmartCut,
    audioOnly,
    /// Whole range re-encoded with ffmpeg's defaults (`yvidtrim.reencode`).
    ffmpegDefaults,
  }

  Mode mode;
  string outputPath;
  string tempDirName;
  string[] concatEntries;
  SmartCutStep[] steps;
  string[] warnings;
}

/// Fluent input parameters for `buildSmartCutPlan`.
struct SmartCutRequest {
  MediaInfo mediaInfo;
  KeyframeIndex keyframes;
  string inputPath;
  string outputPath;
  long markInUs;
  long markOutUs;
  /// When true (default), keeps audio tracks; when false, strips audio (`-an`).
  bool keepAudio = true;

  /// Sets the probed media container and stream metadata.
  ref SmartCutRequest withMediaInfo(MediaInfo v) return {
    mediaInfo = v;
    return this;
  }

  /// Sets the video keyframe timestamp index.
  ref SmartCutRequest withKeyframes(KeyframeIndex v) return {
    keyframes = v;
    return this;
  }

  /// Sets the source media path.
  ref SmartCutRequest withInputPath(string v) return {
    inputPath = v;
    return this;
  }

  /// Sets the resolved target output path.
  ref SmartCutRequest withOutputPath(string v) return {
    outputPath = v;
    return this;
  }

  /// Sets the inclusive In mark in microseconds.
  ref SmartCutRequest withMarkInUs(long v) return {
    markInUs = v;
    return this;
  }

  /// Sets the inclusive Out mark in microseconds.
  ref SmartCutRequest withMarkOutUs(long v) return {
    markOutUs = v;
    return this;
  }

  /// Sets whether exported video keeps audio tracks (false emits `-an`).
  ref SmartCutRequest withKeepAudio(bool v) return {
    keepAudio = v;
    return this;
  }
}

/**
 * Fluent input parameters for `resolveOutputPath` and
 * `resolveOutputPathWithCheck`.
 */
struct OutputPathRequest {
  string inputPath;
  string explicitOutput;
  string outputDir;
  bool overwrite;
  long markInUs;
  long markOutUs;
  /// When true (default), keeps audio tracks; when false, strips audio (`-an`).
  bool keepAudio = true;
  /// Output extension with its dot; empty keeps the input's (or the explicit
  /// output's) extension.
  string containerExt;

  /// Sets the output extension, e.g. `".webm"` (empty keeps the source one).
  ref OutputPathRequest withExtension(string v) return {
    containerExt = v;
    return this;
  }

  /// Sets the source media path.
  ref OutputPathRequest withInputPath(string v) return {
    inputPath = v;
    return this;
  }

  /// Sets the explicit `-o`/`--output` path override.
  ref OutputPathRequest withExplicitOutput(string v) return {
    explicitOutput = v;
    return this;
  }

  /// Sets the `-d`/`--output-dir` override for auto-named exports.
  ref OutputPathRequest withOutputDir(string v) return {
    outputDir = v;
    return this;
  }

  /// Sets whether existing output paths may be overwritten.
  ref OutputPathRequest withOverwrite(bool v) return {
    overwrite = v;
    return this;
  }

  /// Sets the inclusive In mark in microseconds.
  ref OutputPathRequest withMarkInUs(long v) return {
    markInUs = v;
    return this;
  }

  /// Sets the inclusive Out mark in microseconds.
  ref OutputPathRequest withMarkOutUs(long v) return {
    markOutUs = v;
    return this;
  }
}

/// Formats `us` rounded to milliseconds as `HHMMSS_mmm` for filenames.
string formatFilenameTimestamp(long us) {
  import std.format : format;

  const long clamped = us > 0 ? us : 0;
  const long totalMs = (clamped + 500) / 1_000;
  const long totalSec = totalMs / 1_000;
  const long ms = totalMs % 1_000;
  const long hours = totalSec / 3600;
  const long mins = (totalSec % 3600) / 60;
  const long secs = totalSec % 60;
  return format("%02d%02d%02d_%03d", hours, mins, secs, ms);
}

/**
 * Resolves output path using `<dir>/<stem>-<hhmmss_sss>-<hhmmss_sss>.<ext>`
 * unless `req.explicitOutput` is non-empty, avoiding collisions via `existsFn`
 * when `!req.overwrite`. `existsFn` must not be null.
 *
 * A non-empty `req.containerExt` replaces `<ext>`. An explicit output is
 * returned as is when its extension already matches (ignoring case);
 * otherwise its extension is swapped and collisions are avoided as above.
 */
string resolveOutputPathWithCheck(
  in OutputPathRequest req,
  bool delegate(string) existsFn
) {
  import std.path : baseName, buildPath, dirName, extension, setExtension,
    stripExtension;
  import std.string : toLower;

  assert(existsFn !is null, "existsFn must not be null");
  if (req.explicitOutput.length > 0) {
    const string explicit = req.explicitOutput;
    if (req.containerExt.length == 0
        || toLower(extension(explicit)) == toLower(req.containerExt)) {
      return explicit;
    }
    const string swapped = setExtension(explicit, req.containerExt);
    return firstFreePath(
      stripExtension(swapped), req.containerExt, req.overwrite, existsFn
    );
  }
  const string dir =
    req.outputDir.length > 0 ? req.outputDir : dirName(req.inputPath);
  const string base = baseName(req.inputPath);
  const string ext =
    req.containerExt.length > 0 ? req.containerExt : extension(base);
  const string stem = stripExtension(base);
  const string tIn = formatFilenameTimestamp(req.markInUs);
  const string tOut = formatFilenameTimestamp(req.markOutUs);
  const string baseStem = stem ~ "-" ~ tIn ~ "-" ~ tOut;
  const bool bareDir = req.outputDir.length == 0
    && dir == "."
    && !startsWithDotSlash(req.inputPath);
  return firstFreePath(
    bareDir ? baseStem : buildPath(dir, baseStem), ext, req.overwrite, existsFn
  );
}

/// Resolves output path against the real filesystem via `std.file.exists`.
string resolveOutputPath(in OutputPathRequest req) {
  import std.file : exists;

  return resolveOutputPathWithCheck(req, (string p) => exists(p));
}

/// Builds a frame-accurate smart-cut `SmartCutPlan` for `req`.
SmartCutPlan buildSmartCutPlan(in SmartCutRequest req) {
  import std.algorithm : max;

  const string input =
    req.inputPath.length > 0 ? req.inputPath : req.mediaInfo.path;
  const CutRange range =
    cutRangeFromMarks(req.mediaInfo, req.markInUs, req.markOutUs);
  const long tStart = range.startUs;
  const long tEnd = range.endUs;
  const string output = req.outputPath.length > 0
    ? req.outputPath
    : resolveOutputPath(
      OutputPathRequest()
        .withInputPath(input)
        .withMarkInUs(tStart)
        .withMarkOutUs(req.markOutUs > tStart ? req.markOutUs : tStart)
    );

  if (!req.mediaInfo.hasVideo()) {
    return buildAudioOnlyPlan(input, output, tStart, tEnd);
  }

  const long fd = frameDurationOrDefault(req.mediaInfo);
  const long eps = max(1_000L, fd / 2);
  return buildVideoPlan(req, input, output, tStart, tEnd, eps);
}

/// Formats `entries` into an FFmpeg concat demuxer `manifest.txt` payload.
string formatConcatManifest(const(string)[] entries) {
  Appender!string app;
  foreach (entry; entries) {
    app.put("file '");
    foreach (char c; entry) {
      if (c == '\'') {
        app.put("'\\''");
      } else {
        app.put(c);
      }
    }
    app.put("'\n");
  }
  return app.data;
}

/// Quotes `arg` safely for POSIX `/bin/sh` execution.
string shellQuote(string arg) {
  if (isSafeBareShellArg(arg)) {
    return arg;
  }
  Appender!string app;
  app.put('\'');
  foreach (char c; arg) {
    if (c == '\'') {
      app.put("'\\''");
    } else {
      app.put(c);
    }
  }
  app.put('\'');
  return app.data;
}

/// Renders `plan` into copy-pasteable POSIX shell commands for `stdout`.
string formatPlanForStdout(in SmartCutPlan plan) {
  if (plan.steps.length == 0) {
    return "";
  }
  if (plan.tempDirName.length == 0 && plan.steps.length == 1) {
    return formatArgvForShell(plan.steps[0].argv, false) ~ "\n";
  }

  Appender!string app;
  app.put("tmpdir=$(mktemp -d -t yvidtrim.XXXXXX)\n");
  const size_t stepCount = plan.steps.length;
  foreach (idx, ref step; plan.steps) {
    const bool isConcat = idx + 1 == stepCount && plan.concatEntries.length > 0;
    if (isConcat) {
      app.put("cat <<'EOF' > \"$tmpdir/manifest.txt\"\n");
      app.put(formatConcatManifest(plan.concatEntries));
      app.put("EOF\n");
    }
    app.put(formatArgvForShell(step.argv, true));
    app.put('\n');
  }
  app.put("rm -rf \"$tmpdir\"\n");
  return app.data;
}

package(yvidtrim):

/// Source range to export, `startUs` to `endUs` (exclusive).
struct CutRange {
  long startUs;
  long endUs;
}

/// Turns the inclusive In/Out marks into the exported range: the Out frame is
/// included and the range is clamped to the media duration when known.
CutRange cutRangeFromMarks(in MediaInfo info, long markInUs, long markOutUs) {
  import std.algorithm : min;

  const long fd = frameDurationOrDefault(info);
  const long dur = info.durationUs;
  const long tStart = markInUs > 0 ? markInUs : 0;
  const long clampedOut = markOutUs > tStart ? markOutUs : tStart;
  long tEnd = dur > 0 ? min(dur, clampedOut + fd) : clampedOut + fd;
  if (!info.hasVideo()) {
    return CutRange(tStart, tEnd < tStart ? tStart : tEnd);
  }
  if (tEnd <= tStart) {
    tEnd = dur > 0 ? min(dur, tStart + fd) : tStart + fd;
  }
  return CutRange(tStart, tEnd);
}

/// Formats `us` (negative clamps to 0) as ffmpeg seconds.
string formatSecondsUs(long us) {
  import std.format : format;

  const long clamped = us > 0 ? us : 0;
  return format("%d.%06d", clamped / 1_000_000, clamped % 1_000_000);
}

/// Appends `-movflags +faststart` when `outputPath` is an MP4-family file.
void appendFaststart(ref string[] argv, string outputPath) {
  if (isFaststartOutput(outputPath)) {
    argv ~= ["-movflags", "+faststart"];
  }
}

private:

enum string tmpDirToken = "<tmpdir>";

long frameDurationOrDefault(in MediaInfo info) {
  return info.frameDurationUs > 0 ? info.frameDurationUs : 40_000;
}

/// Returns `stemPath ~ ext`, or the first `stemPath_<n> ~ ext` (n from 2) not
/// reported by `existsFn` when `!overwrite` and the former exists.
string firstFreePath(
  string stemPath,
  string ext,
  bool overwrite,
  bool delegate(string) existsFn
) {
  import std.conv : to;

  const string first = stemPath ~ ext;
  if (overwrite || !existsFn(first)) {
    return first;
  }
  for (size_t n = 2; ; ++n) {
    const string candidate = stemPath ~ "_" ~ to!string(n) ~ ext;
    if (!existsFn(candidate)) {
      return candidate;
    }
  }
}

struct VideoCodecSpec {
  string encoder;
  string[] qualityFlags;
  string tempExt;
  bool isFallback;
  bool isH264;
  bool isHevc;
}

bool startsWithDotSlash(string p) {
  return p.length >= 2 && p[0] == '.' && (p[1] == '/' || p[1] == '\\');
}

long absDiff(long a, long b) {
  return a >= b ? (a - b) : (b - a);
}

bool isFaststartOutput(string path) {
  import std.path : extension;
  import std.string : toLower;

  const string ext = toLower(extension(path));
  return ext == ".mp4" || ext == ".m4v" || ext == ".mov" || ext == ".m4a";
}

SmartCutPlan buildAudioOnlyPlan(
  string input,
  string output,
  long tStart,
  long tEnd
) {
  string[] argv = [
    "ffmpeg", "-y",
    "-ss", formatSecondsUs(tStart),
    "-to", formatSecondsUs(tEnd),
    "-i", input,
    "-map", "0:a",
    "-c", "copy",
    "-avoid_negative_ts", "make_zero",
  ];
  appendFaststart(argv, output);
  argv ~= output;

  SmartCutPlan plan;
  plan.mode = SmartCutPlan.Mode.audioOnly;
  plan.outputPath = output;
  plan.steps = [
    SmartCutStep(
      "Stream-copy audio (" ~ formatTimestampMs(tStart)
        ~ " -> " ~ formatTimestampMs(tEnd) ~ ")",
      argv,
      tEnd > tStart ? (tEnd - tStart) : 0
    ),
  ];
  return plan;
}

SmartCutPlan buildVideoPlan(
  in SmartCutRequest req,
  string input,
  string output,
  long tStart,
  long tEnd,
  long eps
) {
  const long dur = req.mediaInfo.durationUs;
  const k1Opt = req.keyframes.atOrAfter(tStart, eps);
  const bool hasK1 = !k1Opt.isNull;
  const long k1 = hasK1 ? k1Opt.get() : (dur > 0 ? dur : tEnd);
  const k2Opt = req.keyframes.atOrBefore(tEnd, eps);
  const bool hasK2 = !k2Opt.isNull;
  const long k2 = hasK2 ? k2Opt.get() : 0;
  const bool startOnKey = hasK1 && absDiff(k1, tStart) <= eps;
  const bool endAtEof = dur > 0 && (dur - tEnd) <= eps;
  const bool endOnKey = endAtEof || (hasK2 && absDiff(tEnd, k2) <= eps);

  if (startOnKey && endOnKey) {
    const long copyStart = k1;
    long copyEnd = endAtEof ? tEnd : k2;
    if (copyEnd <= copyStart) {
      copyEnd = tEnd;
    }
    return buildPureStreamCopyPlan(
      req.mediaInfo, input, output, copyStart, copyEnd, req.keepAudio
    );
  }
  if (k1 >= tEnd - eps || k1 >= k2) {
    return buildFullReencodePlan(
      req.mediaInfo, input, output, tStart, tEnd, req.keepAudio
    );
  }
  return buildHybridPlan(
    req.mediaInfo, input, output,
    tStart, tEnd, k1, k2, startOnKey, endAtEof, endOnKey, req.keepAudio
  );
}

SmartCutPlan buildPureStreamCopyPlan(
  in MediaInfo info,
  string input,
  string output,
  long tStart,
  long tEnd,
  bool keepAudio
) {
  string[] argv = [
    "ffmpeg", "-y",
    "-ss", formatSecondsUs(tStart),
    "-to", formatSecondsUs(tEnd),
    "-i", input,
    "-map", "0:v:0",
  ];
  if (keepAudio && info.hasAudio()) {
    argv ~= ["-map", "0:a?"];
  }
  argv ~= ["-c", "copy"];
  if (!keepAudio) {
    argv ~= "-an";
  }
  argv ~= ["-avoid_negative_ts", "make_zero"];
  appendFaststart(argv, output);
  argv ~= output;

  SmartCutPlan plan;
  plan.mode = SmartCutPlan.Mode.streamCopy;
  plan.outputPath = output;
  plan.steps = [
    SmartCutStep(
      "Stream-copy video (" ~ formatTimestampMs(tStart)
        ~ " -> " ~ formatTimestampMs(tEnd) ~ ")",
      argv,
      tEnd > tStart ? (tEnd - tStart) : 0
    ),
  ];
  return plan;
}

SmartCutPlan buildFullReencodePlan(
  in MediaInfo info,
  string input,
  string output,
  long tStart,
  long tEnd,
  bool keepAudio
) {
  const VideoCodecSpec spec = selectVideoCodec(info, keepAudio);
  SmartCutPlan plan;
  plan.mode = SmartCutPlan.Mode.fullReencode;
  plan.outputPath = output;
  addFallbackWarningIfNeeded(plan, info, spec);

  const long segDur = tEnd > tStart ? (tEnd - tStart) : 0;
  string[] argv = buildReencodeArgv(
    info, spec, input, tStart, segDur, keepAudio
  );
  appendFaststart(argv, output);
  argv ~= output;

  plan.steps = [
    SmartCutStep(
      "Re-encode segment (" ~ formatTimestampMs(tStart)
        ~ " -> " ~ formatTimestampMs(tEnd) ~ ")",
      argv,
      segDur
    ),
  ];
  return plan;
}

SmartCutPlan buildHybridPlan(
  in MediaInfo info,
  string input,
  string output,
  long tStart,
  long tEnd,
  long k1,
  long k2,
  bool startOnKey,
  bool endAtEof,
  bool endOnKey,
  bool keepAudio
) {
  const VideoCodecSpec spec = selectVideoCodec(info, keepAudio);
  SmartCutPlan plan;
  plan.mode = SmartCutPlan.Mode.hybridSmartCut;
  plan.outputPath = output;
  plan.tempDirName = "yvidtrim_smartcut";
  addFallbackWarningIfNeeded(plan, info, spec);
  // The copied body keeps the stored frame layout and rotation metadata, so
  // re-encoded parts must not be turned upright.
  const StreamInfo* video = info.primaryVideo();
  const int rotation = video is null ? 0 : video.rotation;
  const string[] partInputOptions =
    rotation != 0 ? ["-noautorotate"] : null;

  if (!startOnKey) {
    const string headName = "part_head" ~ spec.tempExt;
    const long headDur = k1 > tStart ? (k1 - tStart) : 0;
    string[] headArgv = argvWithInputOptions(buildReencodeArgv(
      info, spec, input, tStart, headDur, keepAudio
    ), partInputOptions);
    headArgv ~= tmpDirToken ~ "/" ~ headName;
    plan.concatEntries ~= headName;
    plan.steps ~= SmartCutStep(
      "Re-encode head (" ~ formatTimestampMs(tStart)
        ~ " -> " ~ formatTimestampMs(k1) ~ ")",
      headArgv,
      headDur
    );
  }

  const long bodyEnd = endAtEof ? tEnd : k2;
  if (k1 < bodyEnd) {
    const string bodyName = "part_body" ~ spec.tempExt;
    string[] bodyArgv = buildBodyCopyArgv(
      info, input, k1, bodyEnd, tmpDirToken ~ "/" ~ bodyName, keepAudio
    );
    plan.concatEntries ~= bodyName;
    plan.steps ~= SmartCutStep(
      "Stream-copy body (" ~ formatTimestampMs(k1)
        ~ " -> " ~ formatTimestampMs(bodyEnd) ~ ")",
      bodyArgv,
      bodyEnd - k1
    );
  }

  if (!endOnKey) {
    const string tailName = "part_tail" ~ spec.tempExt;
    const long tailDur = tEnd > k2 ? (tEnd - k2) : 0;
    string[] tailArgv = argvWithInputOptions(buildReencodeArgv(
      info, spec, input, k2, tailDur, keepAudio
    ), partInputOptions);
    tailArgv ~= tmpDirToken ~ "/" ~ tailName;
    plan.concatEntries ~= tailName;
    plan.steps ~= SmartCutStep(
      "Re-encode tail (" ~ formatTimestampMs(k2)
        ~ " -> " ~ formatTimestampMs(tEnd) ~ ")",
      tailArgv,
      tailDur
    );
  }

  plan.steps ~= SmartCutStep(
    "Concatenate segments",
    argvWithInputOptions(
      buildConcatArgv(info, output, keepAudio),
      concatRotationOptions(rotation)
    ),
    tEnd > tStart ? (tEnd - tStart) : 0
  );
  return plan;
}

/// Returns `argv` with `options` inserted before its `-i`.
string[] argvWithInputOptions(string[] argv, const(string)[] options) {
  import std.algorithm.searching : countUntil;

  const ptrdiff_t at = argv.countUntil("-i");
  assert(at >= 0, "argv must have an input");
  return argv[0 .. at] ~ options.dup ~ argv[at .. $];
}

/**
 * Input options restoring a clockwise `rotation` that the concatenated
 * parts may have lost (MPEG-TS cannot carry it). Null without rotation.
 */
string[] concatRotationOptions(int rotation) {
  import std.conv : to;

  if (rotation == 0) {
    return null;
  }
  // ffmpeg's option is counter-clockwise.
  return ["-display_rotation:v:0", to!string((360 - rotation) % 360)];
}

void addFallbackWarningIfNeeded(
  ref SmartCutPlan plan,
  in MediaInfo info,
  in VideoCodecSpec spec
) {
  if (!spec.isFallback) {
    return;
  }
  const(StreamInfo)* vid = info.primaryVideo();
  const string cname =
    (vid !is null && vid.codecName.length > 0) ? vid.codecName : "unknown";
  plan.warnings ~=
    "Unsupported video codec '" ~ cname
    ~ "' for smart cut; falling back to libx264 in .mkv";
}

VideoCodecSpec selectVideoCodec(in MediaInfo info, bool keepAudio) {
  import std.string : toLower;

  const(StreamInfo)* vid = info.primaryVideo();
  const string codec =
    (vid !is null) ? toLower(vid.codecName) : "";
  const bool tsAudio = !keepAudio || isTsCompatibleAudio(info);

  if (codec == "h264") {
    return VideoCodecSpec(
      "libx264", ["-crf", "18"], tsAudio ? ".ts" : ".mkv",
      false, true, false
    );
  }
  if (codec == "hevc" || codec == "h265") {
    return VideoCodecSpec(
      "libx265", ["-crf", "20"], tsAudio ? ".ts" : ".mkv",
      false, false, true
    );
  }
  if (codec == "vp9") {
    return VideoCodecSpec(
      "libvpx-vp9", ["-crf", "24", "-b:v", "0"], ".mkv",
      false, false, false
    );
  }
  if (codec == "av1") {
    return VideoCodecSpec(
      "libsvtav1", ["-crf", "26"], ".mkv",
      false, false, false
    );
  }
  return VideoCodecSpec(
    "libx264", ["-crf", "18"], ".mkv",
    true, false, false
  );
}

bool isTsCompatibleAudio(in MediaInfo info) {
  import std.string : toLower;

  foreach (ref st; info.streams) {
    if (st.kind != StreamKind.audio) {
      continue;
    }
    const string c = toLower(st.codecName);
    if (c != "aac" && c != "mp3" && c != "ac3" && c != "eac3" && c != "mp2") {
      return false;
    }
  }
  return true;
}

string[] buildBodyCopyArgv(
  in MediaInfo info,
  string input,
  long startUs,
  long endUs,
  string outPart,
  bool keepAudio
) {
  string[] argv = [
    "ffmpeg", "-y",
    "-ss", formatSecondsUs(startUs),
    "-to", formatSecondsUs(endUs),
    "-i", input,
    "-map", "0:v:0",
  ];
  if (keepAudio && info.hasAudio()) {
    argv ~= ["-map", "0:a?"];
  }
  argv ~= ["-c", "copy"];
  if (!keepAudio) {
    argv ~= "-an";
  }
  argv ~= ["-avoid_negative_ts", "make_zero", outPart];
  return argv;
}

string[] buildConcatArgv(in MediaInfo info, string output, bool keepAudio) {
  string[] argv = [
    "ffmpeg", "-y",
    "-f", "concat",
    "-safe", "0",
    "-i", tmpDirToken ~ "/manifest.txt",
    "-map", "0:v:0",
  ];
  if (keepAudio && info.hasAudio()) {
    argv ~= ["-map", "0:a?"];
  }
  argv ~= ["-c", "copy"];
  if (!keepAudio) {
    argv ~= "-an";
  }
  appendFaststart(argv, output);
  argv ~= output;
  return argv;
}

string[] buildReencodeArgv(
  in MediaInfo info,
  in VideoCodecSpec spec,
  string input,
  long startUs,
  long durUs,
  bool keepAudio
) {
  string[] argv = [
    "ffmpeg", "-y",
    "-ss", formatSecondsUs(startUs),
    "-i", input,
    "-t", formatSecondsUs(durUs),
    "-map", "0:v:0",
  ];
  if (keepAudio && info.hasAudio()) {
    argv ~= ["-map", "0:a?"];
  }
  appendVideoEncodeFlags(argv, info.primaryVideo(), spec);
  if (keepAudio) {
    appendAudioEncodeFlags(argv, info);
  } else {
    argv ~= "-an";
  }
  return argv;
}

void appendVideoEncodeFlags(
  ref string[] argv,
  const(StreamInfo)* vid,
  in VideoCodecSpec spec
) {
  argv ~= ["-c:v", spec.encoder];
  if (vid is null) {
    argv ~= spec.qualityFlags;
    return;
  }
  if (vid.pixFmtName.length > 0) {
    argv ~= ["-pix_fmt", vid.pixFmtName];
  }
  appendProfileAndLevel(argv, vid, spec);
  appendFrameRateFlag(argv, vid);
  appendColorFlags(argv, vid);
  argv ~= spec.qualityFlags;
}

void appendProfileAndLevel(
  ref string[] argv,
  const(StreamInfo)* vid,
  in VideoCodecSpec spec
) {
  import std.format : format;
  import std.string : toLower;

  if (spec.isH264) {
    const string prof = mapH264Profile(toLower(vid.profileName));
    if (prof.length > 0) {
      argv ~= ["-profile:v", prof];
    }
    if (vid.level > 0) {
      const string lvl = vid.level >= 10
        ? format("%d.%d", vid.level / 10, vid.level % 10)
        : format("%d", vid.level);
      argv ~= ["-level:v", lvl];
    }
  } else if (spec.isHevc) {
    const string prof = mapHevcProfile(toLower(vid.profileName));
    if (prof.length > 0) {
      argv ~= ["-profile:v", prof];
    }
  }
}

string mapH264Profile(string lowerProf) {
  switch (lowerProf) {
    case "baseline":
    case "constrained baseline":
      return "baseline";
    case "main":
      return "main";
    case "high":
      return "high";
    case "high 10":
    case "high10":
      return "high10";
    case "high 4:2:2":
    case "high422":
      return "high422";
    case "high 4:4:4 predictive":
    case "high444":
      return "high444";
    default:
      return "";
  }
}

string mapHevcProfile(string lowerProf) {
  switch (lowerProf) {
    case "main":
      return "main";
    case "main 10":
    case "main10":
      return "main10";
    case "main still picture":
    case "mainstillpicture":
      return "mainstillpicture";
    default:
      return "";
  }
}

void appendFrameRateFlag(ref string[] argv, const(StreamInfo)* vid) {
  import std.format : format;

  int num = vid.avgFpsNum;
  int den = vid.avgFpsDen;
  if (num <= 0 || den <= 0) {
    num = vid.fpsNum;
    den = vid.fpsDen;
  }
  if (num > 0 && den > 0) {
    const string fps = den == 1
      ? format("%d", num)
      : format("%d/%d", num, den);
    argv ~= ["-r", fps];
  }
}

void appendColorFlags(ref string[] argv, const(StreamInfo)* vid) {
  if (vid.colorPrimaries.length > 0 && vid.colorPrimaries != "unknown") {
    argv ~= ["-color_primaries", vid.colorPrimaries];
  }
  if (vid.colorTrc.length > 0 && vid.colorTrc != "unknown") {
    argv ~= ["-color_trc", vid.colorTrc];
  }
  if (vid.colorMatrix.length > 0 && vid.colorMatrix != "unknown") {
    argv ~= ["-colorspace", vid.colorMatrix];
  }
  if (vid.colorRange == ColorRange.limited) {
    argv ~= ["-color_range", "tv"];
  } else if (vid.colorRange == ColorRange.full) {
    argv ~= ["-color_range", "pc"];
  }
}

void appendAudioEncodeFlags(ref string[] argv, in MediaInfo info) {
  import std.conv : to;

  if (!info.hasAudio()) {
    return;
  }
  const(StreamInfo)[] audioStreams;
  foreach (ref st; info.streams) {
    if (st.kind == StreamKind.audio) {
      audioStreams ~= st;
    }
  }
  if (audioStreams.length == 0) {
    argv ~= ["-c:a", "aac"];
    return;
  }
  const bool single = audioStreams.length == 1;
  foreach (idx, ref st; audioStreams) {
    const string suffix = single ? "" : (":" ~ to!string(idx));
    argv ~= ["-c:a" ~ suffix, mapAudioEncoder(st.codecName)];
    if (st.sampleRate > 0) {
      argv ~= ["-ar" ~ suffix, to!string(st.sampleRate)];
    }
    if (st.channels > 0) {
      argv ~= ["-ac" ~ suffix, to!string(st.channels)];
    }
  }
}

string mapAudioEncoder(string codecName) {
  import std.string : startsWith, toLower;

  const string c = toLower(codecName);
  if (c.startsWith("pcm_")) {
    return c;
  }
  switch (c) {
    case "aac":
      return "aac";
    case "opus":
      return "libopus";
    case "mp3":
      return "libmp3lame";
    case "flac":
      return "flac";
    case "ac3":
      return "ac3";
    case "eac3":
      return "eac3";
    default:
      return "aac";
  }
}

bool isSafeBareShellArg(string arg) {
  if (arg.length == 0) {
    return false;
  }
  foreach (char c; arg) {
    const bool alphaNum =
      (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
      || (c >= '0' && c <= '9');
    const bool sym =
      c == '_' || c == '.' || c == '/' || c == ':'
      || c == '=' || c == '+' || c == '-';
    if (!alphaNum && !sym) {
      return false;
    }
  }
  return true;
}

string formatArgvForShell(const(string)[] argv, bool expandTmpDir) {
  import std.string : indexOf;

  Appender!string app;
  foreach (i, arg; argv) {
    if (i > 0) {
      app.put(' ');
    }
    if (expandTmpDir && indexOf(arg, tmpDirToken) >= 0) {
      app.put(formatArgWithTmpDir(arg));
    } else {
      app.put(shellQuote(arg));
    }
  }
  return app.data;
}

string formatArgWithTmpDir(string arg) {
  import std.string : indexOf;

  Appender!string app;
  size_t pos = 0;
  while (pos < arg.length) {
    const ptrdiff_t hit = indexOf(arg[pos .. $], tmpDirToken);
    if (hit < 0) {
      app.put(shellQuote(arg[pos .. $]));
      break;
    }
    if (hit > 0) {
      app.put(shellQuote(arg[pos .. pos + hit]));
    }
    app.put("\"$tmpdir\"");
    pos += hit + tmpDirToken.length;
  }
  return app.data;
}

version (unittest) {
  import std.algorithm : canFind;

  MediaInfo makeTestVideoInfo(
    string codec,
    string audioCodec,
    long durationUs
  ) {
    MediaInfo info;
    info.path = "/clips/sample.mp4";
    info.durationUs = durationUs;
    info.frameDurationUs = 40_000;
    info.primaryVideoIndex = 0;

    StreamInfo vid;
    vid.index = 0;
    vid.kind = StreamKind.video;
    vid.codecName = codec;
    vid.profileName = codec == "h264" ? "High" : "Main";
    vid.level = codec == "h264" ? 41 : 0;
    vid.pixFmtName = "yuv420p";
    vid.avgFpsNum = 25;
    vid.avgFpsDen = 1;
    vid.colorPrimaries = "bt709";
    vid.colorTrc = "bt709";
    vid.colorMatrix = "bt709";
    vid.colorRange = ColorRange.limited;
    info.streams ~= vid;

    if (audioCodec.length > 0) {
      info.primaryAudioIndex = 1;
      StreamInfo aud;
      aud.index = 1;
      aud.kind = StreamKind.audio;
      aud.codecName = audioCodec;
      aud.sampleRate = 48_000;
      aud.channels = 2;
      info.streams ~= aud;
    }
    return info;
  }

  bool argvHasPair(const(string)[] argv, string k, string v) {
    foreach (i; 0 .. argv.length) {
      if (argv[i] == k && i + 1 < argv.length && argv[i + 1] == v) {
        return true;
      }
    }
    return false;
  }
}

unittest {
  assert(formatFilenameTimestamp(0) == "000000_000");
  assert(formatFilenameTimestamp(-500) == "000000_000");
  assert(formatFilenameTimestamp(192_350_400) == "000312_350");
  assert(formatFilenameTimestamp(600_000_000) == "001000_000");
  assert(formatFilenameTimestamp(999_600) == "000001_000");
}

unittest {
  const string p1 = resolveOutputPathWithCheck(
    OutputPathRequest()
      .withInputPath("/videos/my clip.mp4")
      .withMarkInUs(192_350_000)
      .withMarkOutUs(600_000_000),
    (string p) => false
  );
  assert(p1 == "/videos/my clip-000312_350-001000_000.mp4");

  const string pBare = resolveOutputPathWithCheck(
    OutputPathRequest()
      .withInputPath("my.mp4")
      .withMarkInUs(192_350_000)
      .withMarkOutUs(600_000_000),
    (string p) => false
  );
  assert(pBare == "my-000312_350-001000_000.mp4");

  const string pColl = resolveOutputPathWithCheck(
    OutputPathRequest()
      .withInputPath("/videos/my.mp4")
      .withMarkInUs(0)
      .withMarkOutUs(1_000_000),
    (string p) => p == "/videos/my-000000_000-000001_000.mp4"
      || p == "/videos/my-000000_000-000001_000_2.mp4"
  );
  assert(pColl == "/videos/my-000000_000-000001_000_3.mp4");

  const string pOver = resolveOutputPathWithCheck(
    OutputPathRequest()
      .withInputPath("/videos/my.mp4")
      .withOverwrite(true)
      .withMarkInUs(0)
      .withMarkOutUs(1_000_000),
    (string p) => true
  );
  assert(pOver == "/videos/my-000000_000-000001_000.mp4");

  const string pExpl = resolveOutputPathWithCheck(
    OutputPathRequest()
      .withInputPath("/videos/my.mp4")
      .withExplicitOutput("/out/custom.mkv")
      .withMarkInUs(0)
      .withMarkOutUs(1_000_000),
    (string p) => true
  );
  assert(pExpl == "/out/custom.mkv");
}

unittest {
  import std.path : buildPath;

  const string pAbs = resolveOutputPathWithCheck(
    OutputPathRequest()
      .withInputPath("/videos/my.mp4")
      .withOutputDir("/exports")
      .withMarkInUs(0)
      .withMarkOutUs(1_000_000),
    (string p) => false
  );
  assert(pAbs == "/exports/my-000000_000-000001_000.mp4");

  const string pSlash = resolveOutputPathWithCheck(
    OutputPathRequest()
      .withInputPath("my.mp4")
      .withOutputDir("/exports/")
      .withMarkInUs(0)
      .withMarkOutUs(1_000_000),
    (string p) => false
  );
  assert(pSlash == "/exports/my-000000_000-000001_000.mp4");

  const string pRelDot = resolveOutputPathWithCheck(
    OutputPathRequest()
      .withInputPath("my.mp4")
      .withOutputDir(".")
      .withMarkInUs(0)
      .withMarkOutUs(1_000_000),
    (string p) => false
  );
  assert(pRelDot == buildPath(".", "my-000000_000-000001_000.mp4"));
  assert(pRelDot != "my-000000_000-000001_000.mp4");

  const string pRelSub = resolveOutputPathWithCheck(
    OutputPathRequest()
      .withInputPath("/videos/my.mp4")
      .withOutputDir("out")
      .withMarkInUs(0)
      .withMarkOutUs(1_000_000),
    (string p) => false
  );
  assert(pRelSub == buildPath("out", "my-000000_000-000001_000.mp4"));

  const string pDirColl = resolveOutputPathWithCheck(
    OutputPathRequest()
      .withInputPath("/videos/my.mp4")
      .withOutputDir("/exports")
      .withMarkInUs(0)
      .withMarkOutUs(1_000_000),
    (string p) => p == "/exports/my-000000_000-000001_000.mp4"
  );
  assert(pDirColl == "/exports/my-000000_000-000001_000_2.mp4");

  const string pDirOver = resolveOutputPathWithCheck(
    OutputPathRequest()
      .withInputPath("/videos/my.mp4")
      .withOutputDir("/exports")
      .withOverwrite(true)
      .withMarkInUs(0)
      .withMarkOutUs(1_000_000),
    (string p) => true
  );
  assert(pDirOver == "/exports/my-000000_000-000001_000.mp4");
}

unittest {
  // Scenario B: Pure stream copy aligned to keyframes.
  MediaInfo info = makeTestVideoInfo("h264", "aac", 10_000_000);
  const kf = KeyframeIndex([0, 2_000_000, 4_000_000, 6_000_000, 8_000_000]);
  const req = SmartCutRequest()
    .withMediaInfo(info)
    .withKeyframes(kf)
    .withInputPath("/clips/in.mp4")
    .withOutputPath("/clips/out.mp4")
    .withMarkInUs(2_000_000)
    .withMarkOutUs(5_960_000);
  const plan = buildSmartCutPlan(req);
  assert(plan.mode == SmartCutPlan.Mode.streamCopy);
  assert(plan.tempDirName.length == 0);
  assert(plan.steps.length == 1);
  assert(plan.steps[0].durUs == 4_000_000);
  assert(argvHasPair(plan.steps[0].argv, "-c", "copy"));
  assert(argvHasPair(plan.steps[0].argv, "-movflags", "+faststart"));
}

unittest {
  // Scenario C: Intra-GOP re-encode (no keyframe between tStart and tEnd).
  MediaInfo info = makeTestVideoInfo("h264", "aac", 10_000_000);
  const kf = KeyframeIndex([0, 2_000_000, 4_000_000]);
  const req = SmartCutRequest()
    .withMediaInfo(info)
    .withKeyframes(kf)
    .withInputPath("/clips/in.mp4")
    .withOutputPath("/clips/out.mkv")
    .withMarkInUs(2_500_000)
    .withMarkOutUs(3_500_000);
  const plan = buildSmartCutPlan(req);
  assert(plan.mode == SmartCutPlan.Mode.fullReencode);
  assert(plan.tempDirName.length == 0);
  assert(plan.steps.length == 1);
  assert(argvHasPair(plan.steps[0].argv, "-c:v", "libx264"));
  assert(argvHasPair(plan.steps[0].argv, "-profile:v", "high"));
  assert(argvHasPair(plan.steps[0].argv, "-level:v", "4.1"));
  assert(argvHasPair(plan.steps[0].argv, "-c:a", "aac"));
  assert(!argvHasPair(plan.steps[0].argv, "-movflags", "+faststart"));
}

unittest {
  // Scenario A (3-part): Head + Body + Tail + Concat with .ts intermediate.
  MediaInfo info = makeTestVideoInfo("h264", "aac", 10_000_000);
  const kf = KeyframeIndex([0, 2_000_000, 4_000_000, 6_000_000, 8_000_000]);
  const req = SmartCutRequest()
    .withMediaInfo(info)
    .withKeyframes(kf)
    .withInputPath("/clips/in.mp4")
    .withOutputPath("/clips/out.mp4")
    .withMarkInUs(1_000_000)
    .withMarkOutUs(7_000_000);
  const plan = buildSmartCutPlan(req);
  assert(plan.mode == SmartCutPlan.Mode.hybridSmartCut);
  assert(plan.tempDirName.length > 0);
  assert(
    plan.concatEntries == ["part_head.ts", "part_body.ts", "part_tail.ts"]
  );
  assert(plan.steps.length == 4);
  assert(argvHasPair(plan.steps[0].argv, "-c:v", "libx264"));
  assert(argvHasPair(plan.steps[1].argv, "-c", "copy"));
  assert(argvHasPair(plan.steps[2].argv, "-c:v", "libx264"));
  assert(argvHasPair(plan.steps[3].argv, "-f", "concat"));
  assert(argvHasPair(plan.steps[3].argv, "-movflags", "+faststart"));
}

unittest {
  // Scenario A (2-part: Head + Body when ending on keyframe).
  MediaInfo info = makeTestVideoInfo("hevc", "mp3", 10_000_000);
  const kf = KeyframeIndex([0, 2_000_000, 4_000_000, 6_000_000]);
  const req = SmartCutRequest()
    .withMediaInfo(info)
    .withKeyframes(kf)
    .withInputPath("/clips/in.mp4")
    .withOutputPath("/clips/out.mp4")
    .withMarkInUs(1_000_000)
    .withMarkOutUs(5_960_000);
  const plan = buildSmartCutPlan(req);
  assert(plan.mode == SmartCutPlan.Mode.hybridSmartCut);
  assert(plan.concatEntries == ["part_head.ts", "part_body.ts"]);
  assert(plan.steps.length == 3);
  assert(argvHasPair(plan.steps[0].argv, "-c:v", "libx265"));
  assert(argvHasPair(plan.steps[0].argv, "-c:a", "libmp3lame"));
}

unittest {
  // Scenario A (2-part: Body + Tail) and .ts -> .mkv switching for Opus audio.
  MediaInfo info = makeTestVideoInfo("h264", "opus", 10_000_000);
  const kf = KeyframeIndex([0, 2_000_000, 4_000_000, 6_000_000]);
  const req = SmartCutRequest()
    .withMediaInfo(info)
    .withKeyframes(kf)
    .withInputPath("/clips/in.mkv")
    .withOutputPath("/clips/out.mkv")
    .withMarkInUs(2_000_000)
    .withMarkOutUs(7_000_000);
  const plan = buildSmartCutPlan(req);
  assert(plan.mode == SmartCutPlan.Mode.hybridSmartCut);
  assert(plan.concatEntries == ["part_body.mkv", "part_tail.mkv"]);
  assert(plan.steps.length == 3);
  assert(argvHasPair(plan.steps[1].argv, "-c:a", "libopus"));
}

unittest {
  // VP9, AV1, and fallback codec handling.
  const kf = KeyframeIndex([0, 4_000_000]);
  const vp9Plan = buildSmartCutPlan(
    SmartCutRequest()
      .withMediaInfo(makeTestVideoInfo("vp9", "flac", 8_000_000))
      .withKeyframes(kf)
      .withInputPath("/a.webm")
      .withOutputPath("/b.mkv")
      .withMarkInUs(1_000_000)
      .withMarkOutUs(3_000_000)
  );
  assert(vp9Plan.warnings.length == 0);
  assert(argvHasPair(vp9Plan.steps[0].argv, "-c:v", "libvpx-vp9"));
  assert(argvHasPair(vp9Plan.steps[0].argv, "-b:v", "0"));
  assert(argvHasPair(vp9Plan.steps[0].argv, "-c:a", "flac"));

  const av1Plan = buildSmartCutPlan(
    SmartCutRequest()
      .withMediaInfo(makeTestVideoInfo("av1", "pcm_s16le", 8_000_000))
      .withKeyframes(kf)
      .withInputPath("/a.mkv")
      .withOutputPath("/b.mkv")
      .withMarkInUs(1_000_000)
      .withMarkOutUs(3_000_000)
  );
  assert(av1Plan.warnings.length == 0);
  assert(argvHasPair(av1Plan.steps[0].argv, "-c:v", "libsvtav1"));
  assert(argvHasPair(av1Plan.steps[0].argv, "-c:a", "pcm_s16le"));

  const fbPlan = buildSmartCutPlan(
    SmartCutRequest()
      .withMediaInfo(makeTestVideoInfo("mpeg2video", "", 8_000_000))
      .withKeyframes(kf)
      .withInputPath("/a.mpg")
      .withOutputPath("/b.mkv")
      .withMarkInUs(1_000_000)
      .withMarkOutUs(3_000_000)
  );
  assert(fbPlan.warnings.length == 1);
  assert(argvHasPair(fbPlan.steps[0].argv, "-c:v", "libx264"));
  assert(!canFind(fbPlan.steps[0].argv, "0:a?"));
}

unittest {
  // Audio-only mode and faststart on .m4a.
  MediaInfo info;
  info.path = "/audio/song.m4a";
  info.durationUs = 10_000_000;
  info.primaryAudioIndex = 0;
  StreamInfo aud;
  aud.index = 0;
  aud.kind = StreamKind.audio;
  aud.codecName = "aac";
  info.streams ~= aud;

  const plan = buildSmartCutPlan(
    SmartCutRequest()
      .withMediaInfo(info)
      .withInputPath("/audio/song.m4a")
      .withOutputPath("/audio/cut.m4a")
      .withMarkInUs(1_000_000)
      .withMarkOutUs(10_000_000)
  );
  assert(plan.mode == SmartCutPlan.Mode.audioOnly);
  assert(plan.steps.length == 1);
  assert(plan.steps[0].durUs == 9_000_000);
  assert(argvHasPair(plan.steps[0].argv, "-map", "0:a"));
  assert(argvHasPair(plan.steps[0].argv, "-c", "copy"));
  assert(argvHasPair(plan.steps[0].argv, "-movflags", "+faststart"));
}

unittest {
  // Shell quoting and multi-step stdout script formatting.
  assert(shellQuote("") == "''");
  assert(shellQuote("ffmpeg") == "ffmpeg");
  assert(shellQuote("my clip.mp4") == "'my clip.mp4'");
  assert(shellQuote("it's.mp4") == "'it'\\''s.mp4'");

  MediaInfo info = makeTestVideoInfo("h264", "aac", 10_000_000);
  const kf = KeyframeIndex([0, 2_000_000, 4_000_000, 6_000_000]);
  const plan = buildSmartCutPlan(
    SmartCutRequest()
      .withMediaInfo(info)
      .withKeyframes(kf)
      .withInputPath("/my clips/in's.mp4")
      .withOutputPath("/my clips/out.mp4")
      .withMarkInUs(1_000_000)
      .withMarkOutUs(5_960_000)
  );
  const string sh = formatPlanForStdout(plan);
  assert(canFind(sh, "tmpdir=$(mktemp -d"));
  assert(canFind(sh, "cat <<'EOF' > \"$tmpdir/manifest.txt\""));
  assert(canFind(sh, "file 'part_head.ts'"));
  assert(canFind(sh, "\"$tmpdir\"/part_head.ts"));
  assert(canFind(sh, "rm -rf \"$tmpdir\""));
  assert(canFind(sh, "'/my clips/in'\\''s.mp4'"));
}

unittest {
  // Rotated source: re-encoded parts keep the stored layout like the copied
  // body, and the concat step restores the rotation metadata.
  const kf = KeyframeIndex([0, 2_000_000, 4_000_000, 6_000_000, 8_000_000]);
  SmartCutPlan planFor(int rotation) {
    MediaInfo info = makeTestVideoInfo("h264", "aac", 10_000_000);
    info.streams[0].rotation = rotation;
    return buildSmartCutPlan(
      SmartCutRequest()
        .withMediaInfo(info)
        .withKeyframes(kf)
        .withInputPath("/v/in.mp4")
        .withOutputPath("/v/out.mp4")
        .withMarkInUs(1_000_000)
        .withMarkOutUs(7_000_000)
    );
  }

  const upright = planFor(0);
  foreach (ref st; upright.steps) {
    assert(!canFind(st.argv, "-noautorotate"));
    assert(!canFind(st.argv, "-display_rotation:v:0"));
  }

  const turned = planFor(90);
  assert(turned.mode == SmartCutPlan.Mode.hybridSmartCut);
  assert(turned.steps.length == 4);
  foreach (i; [0, 2]) { // head and tail
    const argv = turned.steps[i].argv;
    assert(canFind(argv, ["-noautorotate", "-i"]));
  }
  assert(!canFind(turned.steps[1].argv, "-noautorotate"));
  // ffmpeg's option is counter-clockwise: 90 clockwise is 270.
  assert(canFind(turned.steps[3].argv, ["-display_rotation:v:0", "270", "-i"]));
}

unittest {
  // keepAudio == false omits audio mapping/encoding and passes -an in all
  // video plan modes (streamCopy, fullReencode, hybridSmartCut).
  MediaInfo info = makeTestVideoInfo("h264", "aac", 10_000_000);
  const kf = KeyframeIndex([0, 2_000_000, 4_000_000, 6_000_000, 8_000_000]);

  const copyPlan = buildSmartCutPlan(
    SmartCutRequest()
      .withMediaInfo(info)
      .withKeyframes(kf)
      .withInputPath("/v/in.mp4")
      .withOutputPath("/v/out.mp4")
      .withMarkInUs(2_000_000)
      .withMarkOutUs(5_960_000)
      .withKeepAudio(false)
  );
  assert(copyPlan.mode == SmartCutPlan.Mode.streamCopy);
  assert(canFind(copyPlan.steps[0].argv, "-an"));
  assert(!argvHasPair(copyPlan.steps[0].argv, "-map", "0:a?"));

  const reencPlan = buildSmartCutPlan(
    SmartCutRequest()
      .withMediaInfo(info)
      .withKeyframes(kf)
      .withInputPath("/v/in.mp4")
      .withOutputPath("/v/out.mp4")
      .withMarkInUs(500_000)
      .withMarkOutUs(1_500_000)
      .withKeepAudio(false)
  );
  assert(reencPlan.mode == SmartCutPlan.Mode.fullReencode);
  assert(canFind(reencPlan.steps[0].argv, "-an"));
  assert(!argvHasPair(reencPlan.steps[0].argv, "-map", "0:a?"));
  assert(!canFind(reencPlan.steps[0].argv, "-c:a"));

  const hybridPlan = buildSmartCutPlan(
    SmartCutRequest()
      .withMediaInfo(info)
      .withKeyframes(kf)
      .withInputPath("/v/in.mp4")
      .withOutputPath("/v/out.mp4")
      .withMarkInUs(1_000_000)
      .withMarkOutUs(7_000_000)
      .withKeepAudio(false)
  );
  assert(hybridPlan.mode == SmartCutPlan.Mode.hybridSmartCut);
  foreach (ref st; hybridPlan.steps) {
    assert(canFind(st.argv, "-an"));
    assert(!argvHasPair(st.argv, "-map", "0:a?"));
    assert(!canFind(st.argv, "-c:a"));
  }
}
