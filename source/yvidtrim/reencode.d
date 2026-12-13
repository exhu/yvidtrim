/**
 * Full re-encode export path: one ffmpeg step using ffmpeg's default codecs
 * for the chosen container. `yvidtrim.smartcut` is the path without
 * re-encoding; both produce a `SmartCutPlan` run by the same `ExportRunner`.
 */
module yvidtrim.reencode;

import yvidtrim.media.probe : formatTimestampMs, MediaInfo;
import yvidtrim.model : CropRect, ScaleSize;
import yvidtrim.smartcut.planner : appendFaststart, CutRange,
  cutRangeFromMarks, formatSecondsUs, SmartCutPlan, SmartCutStep;

/// Output container of a re-encoded export.
enum ReencodeContainer {
  mp4,
  webm,
}

/// File extension, with its dot, of `container`.
string extensionFromContainer(ReencodeContainer container) nothrow @safe @nogc {
  final switch (container) {
    case ReencodeContainer.mp4:
      return ".mp4";
    case ReencodeContainer.webm:
      return ".webm";
  }
}

/// Fluent input parameters for `buildReencodePlan`.
struct ReencodeRequest {
  MediaInfo mediaInfo;
  string inputPath;
  /// Target path; its extension selects ffmpeg's container and codecs.
  string outputPath;
  long markInUs;
  long markOutUs;
  /// When false, strips audio (`-an`). Ignored for audio-only media.
  bool keepAudio = true;
  bool cropEnabled;
  CropRect cropRect;
  /// When true, appends `pad=ceil(iw/2)*2:ceil(ih/2)*2` after `crop`;
  /// ignored while scaling, which sets the output size.
  bool cropPadEven;
  /// When true, scales the (cropped) video to `scaleSize`, square pixels.
  bool scaleEnabled;
  ScaleSize scaleSize;
  /// When true, appends the even-dimension `pad` after `scale`.
  bool scalePadEven;

  /// Sets the probed media container and stream metadata.
  ref ReencodeRequest withMediaInfo(MediaInfo v) return {
    mediaInfo = v;
    return this;
  }

  /// Sets the source media path.
  ref ReencodeRequest withInputPath(string v) return {
    inputPath = v;
    return this;
  }

  /// Sets the resolved target output path.
  ref ReencodeRequest withOutputPath(string v) return {
    outputPath = v;
    return this;
  }

  /// Sets the inclusive In mark in microseconds.
  ref ReencodeRequest withMarkInUs(long v) return {
    markInUs = v;
    return this;
  }

  /// Sets the inclusive Out mark in microseconds.
  ref ReencodeRequest withMarkOutUs(long v) return {
    markOutUs = v;
    return this;
  }

  /// Sets whether audio tracks are kept.
  ref ReencodeRequest withKeepAudio(bool v) return {
    keepAudio = v;
    return this;
  }

  /// Enables or disables video cropping with `rect`.
  ref ReencodeRequest withCrop(bool enabled, CropRect rect) return {
    cropEnabled = enabled;
    cropRect = rect;
    return this;
  }

  /// Sets whether cropped output is padded to even dimensions.
  ref ReencodeRequest withCropPadEven(bool v) return {
    cropPadEven = v;
    return this;
  }

  /// Enables or disables video scaling to `size`.
  ref ReencodeRequest withScale(bool enabled, ScaleSize size) return {
    scaleEnabled = enabled;
    scaleSize = size;
    return this;
  }

  /// Sets whether scaled output is padded to even dimensions.
  ref ReencodeRequest withScalePadEven(bool v) return {
    scalePadEven = v;
    return this;
  }
}

/// Builds the single-step re-encode plan for `req` (paths must be set).
SmartCutPlan buildReencodePlan(in ReencodeRequest req) {
  assert(req.inputPath.length > 0, "inputPath is required");
  assert(req.outputPath.length > 0, "outputPath is required");
  const CutRange range =
    cutRangeFromMarks(req.mediaInfo, req.markInUs, req.markOutUs);
  const long durUs = range.endUs - range.startUs;

  string[] argv = [
    "ffmpeg", "-y",
    "-ss", formatSecondsUs(range.startUs),
    "-i", req.inputPath,
    "-t", formatSecondsUs(durUs),
  ];
  appendStreamMaps(argv, req);
  appendVideoFilters(argv, req);
  appendFaststart(argv, req.outputPath);
  argv ~= req.outputPath;

  SmartCutPlan plan;
  plan.mode = SmartCutPlan.Mode.ffmpegDefaults;
  plan.outputPath = req.outputPath;
  plan.steps = [
    SmartCutStep(
      "Re-encode (" ~ formatTimestampMs(range.startUs)
        ~ " -> " ~ formatTimestampMs(range.endUs) ~ ")",
      argv,
      durUs
    ),
  ];
  return plan;
}

private:

/// Selects the streams to encode; no codec or quality flags on purpose.
void appendStreamMaps(ref string[] argv, in ReencodeRequest req) {
  if (!req.mediaInfo.hasVideo()) {
    argv ~= ["-map", "0:a"];
    return;
  }
  argv ~= ["-map", "0:v:0"];
  if (!req.keepAudio) {
    argv ~= "-an";
  } else if (req.mediaInfo.hasAudio()) {
    argv ~= ["-map", "0:a?"];
  }
}

/// Appends `-vf` with crop, then scale, then even-dimension pad, for video.
void appendVideoFilters(ref string[] argv, in ReencodeRequest req) {
  if (!req.mediaInfo.hasVideo()) {
    return;
  }
  import std.array : join;
  import std.format : format;

  string[] filters;
  if (req.cropEnabled) {
    filters ~= format!"crop=%d:%d:%d:%d"(
      req.cropRect.w, req.cropRect.h, req.cropRect.x, req.cropRect.y
    );
  }
  if (req.scaleEnabled) {
    // setsar: scale alone would keep the old display aspect through the SAR.
    filters ~= format!"scale=%d:%d,setsar=1"(req.scaleSize.w, req.scaleSize.h);
  }
  const bool pad = req.scaleEnabled
    ? req.scalePadEven
    : req.cropEnabled && req.cropPadEven;
  if (pad) {
    filters ~= "pad=ceil(iw/2)*2:ceil(ih/2)*2";
  }
  if (filters.length > 0) {
    argv ~= ["-vf", filters.join(",")];
  }
}

version (unittest) {
  import yvidtrim.media.probe : StreamInfo, StreamKind;

  MediaInfo makeInfo(bool video, bool audio) {
    MediaInfo info;
    info.durationUs = 10_000_000;
    info.frameDurationUs = 40_000;
    if (video) {
      StreamInfo vid;
      vid.index = 0;
      vid.kind = StreamKind.video;
      info.primaryVideoIndex = 0;
      info.streams ~= vid;
    }
    if (audio) {
      StreamInfo aud;
      aud.index = video ? 1 : 0;
      aud.kind = StreamKind.audio;
      info.primaryAudioIndex = aud.index;
      info.streams ~= aud;
    }
    return info;
  }

  ReencodeRequest makeRequest(MediaInfo info, string output) {
    ReencodeRequest req;
    req.withMediaInfo(info)
      .withInputPath("/v/in.mkv")
      .withOutputPath(output)
      .withMarkInUs(1_000_000)
      .withMarkOutUs(2_960_000);
    return req;
  }
}

unittest {
  assert(extensionFromContainer(ReencodeContainer.mp4) == ".mp4");
  assert(extensionFromContainer(ReencodeContainer.webm) == ".webm");

  const mp4 = buildReencodePlan(makeRequest(makeInfo(true, true), "/o.mp4"));
  assert(mp4.mode == SmartCutPlan.Mode.ffmpegDefaults);
  assert(mp4.outputPath == "/o.mp4" && mp4.tempDirName.length == 0);
  assert(mp4.steps.length == 1 && mp4.steps[0].durUs == 2_000_000);
  assert(mp4.steps[0].argv == [
    "ffmpeg", "-y", "-ss", "1.000000", "-i", "/v/in.mkv", "-t", "2.000000",
    "-map", "0:v:0", "-map", "0:a?", "-movflags", "+faststart", "/o.mp4",
  ]);

  auto req = makeRequest(makeInfo(true, true), "/o.webm");
  req.withKeepAudio(false);
  assert(buildReencodePlan(req).steps[0].argv == [
    "ffmpeg", "-y", "-ss", "1.000000", "-i", "/v/in.mkv", "-t", "2.000000",
    "-map", "0:v:0", "-an", "/o.webm",
  ]);

  const audio =
    buildReencodePlan(makeRequest(makeInfo(false, true), "/o.webm"));
  assert(audio.steps[0].argv[$ - 3 .. $] == ["-map", "0:a", "/o.webm"]);

  auto cropReq = makeRequest(makeInfo(true, true), "/o.mp4");
  cropReq.withCrop(true, CropRect(10, 20, 640, 360));
  assert(buildReencodePlan(cropReq).steps[0].argv == [
    "ffmpeg", "-y", "-ss", "1.000000", "-i", "/v/in.mkv", "-t", "2.000000",
    "-map", "0:v:0", "-map", "0:a?",
    "-vf", "crop=640:360:10:20",
    "-movflags", "+faststart", "/o.mp4",
  ]);

  cropReq.withCrop(true, CropRect(5, 7, 641, 361)).withCropPadEven(true);
  assert(buildReencodePlan(cropReq).steps[0].argv == [
    "ffmpeg", "-y", "-ss", "1.000000", "-i", "/v/in.mkv", "-t", "2.000000",
    "-map", "0:v:0", "-map", "0:a?",
    "-vf", "crop=641:361:5:7,pad=ceil(iw/2)*2:ceil(ih/2)*2",
    "-movflags", "+faststart", "/o.mp4",
  ]);

  auto audioCropReq = makeRequest(makeInfo(false, true), "/o.webm");
  audioCropReq.withCrop(true, CropRect(0, 0, 100, 100)).withCropPadEven(true);
  assert(buildReencodePlan(audioCropReq).steps[0].argv[$ - 3 .. $]
    == ["-map", "0:a", "/o.webm"]);

  string filtersOf(in ReencodeRequest r) {
    import std.algorithm.searching : countUntil;

    const argv = buildReencodePlan(r).steps[0].argv;
    const i = argv.countUntil("-vf");
    return i < 0 ? "" : argv[i + 1];
  }

  auto scaleReq = makeRequest(makeInfo(true, true), "/o.mp4");
  scaleReq.withScale(true, ScaleSize(1280, 720));
  assert(filtersOf(scaleReq) == "scale=1280:720,setsar=1");
  // The crop pad is skipped while scaling; the scale pad applies.
  scaleReq.withCrop(true, CropRect(5, 7, 641, 361)).withCropPadEven(true);
  assert(filtersOf(scaleReq) == "crop=641:361:5:7,scale=1280:720,setsar=1");
  scaleReq.withScale(true, ScaleSize(641, 361)).withScalePadEven(true);
  assert(filtersOf(scaleReq) == "crop=641:361:5:7,scale=641:361,setsar=1,"
    ~ "pad=ceil(iw/2)*2:ceil(ih/2)*2");
  scaleReq.withScale(false, ScaleSize(641, 361)).withCropPadEven(false);
  assert(filtersOf(scaleReq) == "crop=641:361:5:7");
}

// Container extension in output paths: auto names, `-o` swap, collisions.
unittest {
  import yvidtrim.smartcut.planner : OutputPathRequest,
    resolveOutputPathWithCheck;

  OutputPathRequest req;
  req.withInputPath("/v/in.mkv")
    .withExtension(".webm")
    .withMarkOutUs(1_000_000);
  const string auto1 = "/v/in-000000_000-000001_000.webm";
  assert(resolveOutputPathWithCheck(req, (string p) => false) == auto1);
  assert(resolveOutputPathWithCheck(req, (string p) => p == auto1)
    == "/v/in-000000_000-000001_000_2.webm");

  req.withExplicitOutput("/out/a.mkv");
  assert(resolveOutputPathWithCheck(req, (string p) => false) == "/out/a.webm");
  assert(resolveOutputPathWithCheck(req, (string p) => p == "/out/a.webm")
    == "/out/a_2.webm");
  req.withOverwrite(true);
  assert(resolveOutputPathWithCheck(req, (string p) => true) == "/out/a.webm");

  req.withOverwrite(false).withExplicitOutput("/out/b.WEBM");
  assert(resolveOutputPathWithCheck(req, (string p) => true) == "/out/b.WEBM");
  req.withExplicitOutput("/out/noext");
  assert(resolveOutputPathWithCheck(req, (string p) => false)
    == "/out/noext.webm");
}
