/**
 * Full re-encode export path: one ffmpeg step using ffmpeg's default codecs
 * for the chosen container, or the explicitly selected video/audio codecs and
 * quality/bitrate/profile. `yvidtrim.smartcut` is the path without
 * re-encoding; both produce a `SmartCutPlan` run by the same `ExportRunner`.
 */
module yvidtrim.reencode;

import yvidtrim.media.probe : formatTimestampMs, MediaInfo, StreamKind;
import yvidtrim.model : CropRect, ScaleSize;
import yvidtrim.smartcut.planner : appendFaststart, CutRange,
  cutRangeFromMarks, formatSecondsUs, SmartCutPlan, SmartCutStep;

/// Output container of a re-encoded export.
enum ReencodeContainer {
  mp4,
  webm,
  mkv,
  mov,
}

/// File extension, with its dot, of `container`.
string extensionFromContainer(ReencodeContainer container) nothrow @safe @nogc {
  final switch (container) {
    case ReencodeContainer.mp4:
      return ".mp4";
    case ReencodeContainer.webm:
      return ".webm";
    case ReencodeContainer.mkv:
      return ".mkv";
    case ReencodeContainer.mov:
      return ".mov";
  }
}

/// Selectable video encoders for re-encoded exports.
enum VideoCodec {
  x264,
  x265,
  vp9,
  av1,
  prores,
}

/// Selectable audio encoders for re-encoded exports.
enum AudioCodec {
  aac,
  opus,
  pcm,
  flac,
}

/// Profile of the `prores_ks` video encoder.
enum ProresProfile {
  lt,
  proxy,
  standard,
}

/// CRF range and default quality value of a video codec.
struct VideoQualityRange {
  bool hasCrf;
  int minCrf;
  int maxCrf;
  int defaultCrf;
}

/// Minimum and maximum allowed audio bitrate in kbit/s.
enum int minAudioBitrateKbps = 16;
enum int maxAudioBitrateKbps = 2048;

/// Allowed video codecs for `container`.
const(VideoCodec)[] videoCodecsForContainer(
  ReencodeContainer container
) pure nothrow @safe @nogc {
  static immutable VideoCodec[] mp4Codecs = [VideoCodec.x264, VideoCodec.x265];
  static immutable VideoCodec[] webmCodecs = [VideoCodec.vp9, VideoCodec.av1];
  static immutable VideoCodec[] mkvCodecs = [
    VideoCodec.vp9, VideoCodec.av1, VideoCodec.prores,
  ];
  static immutable VideoCodec[] movCodecs = [VideoCodec.prores];

  final switch (container) {
    case ReencodeContainer.mp4:
      return mp4Codecs;
    case ReencodeContainer.webm:
      return webmCodecs;
    case ReencodeContainer.mkv:
      return mkvCodecs;
    case ReencodeContainer.mov:
      return movCodecs;
  }
}

/// Allowed audio codecs for `container`.
const(AudioCodec)[] audioCodecsForContainer(
  ReencodeContainer container
) pure nothrow @safe @nogc {
  static immutable AudioCodec[] mp4Codecs = [AudioCodec.aac];
  static immutable AudioCodec[] webmCodecs = [AudioCodec.opus];
  static immutable AudioCodec[] mkvCodecs = [
    AudioCodec.opus, AudioCodec.pcm, AudioCodec.flac,
  ];
  static immutable AudioCodec[] movCodecs = [AudioCodec.pcm];

  final switch (container) {
    case ReencodeContainer.mp4:
      return mp4Codecs;
    case ReencodeContainer.webm:
      return webmCodecs;
    case ReencodeContainer.mkv:
      return mkvCodecs;
    case ReencodeContainer.mov:
      return movCodecs;
  }
}

/// Default video codec for `container`.
VideoCodec defaultVideoCodec(
  ReencodeContainer container
) pure nothrow @safe @nogc {
  final switch (container) {
    case ReencodeContainer.mp4:
      return VideoCodec.x264;
    case ReencodeContainer.webm:
      return VideoCodec.vp9;
    case ReencodeContainer.mkv:
      return VideoCodec.av1;
    case ReencodeContainer.mov:
      return VideoCodec.prores;
  }
}

/// Default audio codec for `container`.
AudioCodec defaultAudioCodec(
  ReencodeContainer container
) pure nothrow @safe @nogc {
  final switch (container) {
    case ReencodeContainer.mp4:
      return AudioCodec.aac;
    case ReencodeContainer.webm:
      return AudioCodec.opus;
    case ReencodeContainer.mkv:
      return AudioCodec.opus;
    case ReencodeContainer.mov:
      return AudioCodec.pcm;
  }
}

/// True when `codec` is supported in `container`.
bool isVideoCodecAllowed(
  ReencodeContainer container, VideoCodec codec
) pure nothrow @safe @nogc {
  foreach (allowed; videoCodecsForContainer(container)) {
    if (allowed == codec) {
      return true;
    }
  }
  return false;
}

/// True when `codec` is supported in `container`.
bool isAudioCodecAllowed(
  ReencodeContainer container, AudioCodec codec
) pure nothrow @safe @nogc {
  foreach (allowed; audioCodecsForContainer(container)) {
    if (allowed == codec) {
      return true;
    }
  }
  return false;
}

/// ffmpeg encoder name of `codec`.
string ffmpegVideoCodecName(VideoCodec codec) pure nothrow @safe @nogc {
  final switch (codec) {
    case VideoCodec.x264:
      return "libx264";
    case VideoCodec.x265:
      return "libx265";
    case VideoCodec.vp9:
      return "libvpx-vp9";
    case VideoCodec.av1:
      return "libsvtav1";
    case VideoCodec.prores:
      return "prores_ks";
  }
}

/// ffmpeg encoder name of `codec`.
string ffmpegAudioCodecName(AudioCodec codec) pure nothrow @safe @nogc {
  final switch (codec) {
    case AudioCodec.aac:
      return "aac";
    case AudioCodec.opus:
      return "libopus";
    case AudioCodec.pcm:
      return "pcm_s16le";
    case AudioCodec.flac:
      return "flac";
  }
}

/// ffmpeg `-profile:v` value for `profile`.
string ffmpegProresProfileValue(
  ProresProfile profile
) pure nothrow @safe @nogc {
  final switch (profile) {
    case ProresProfile.lt:
      return "1";
    case ProresProfile.proxy:
      return "0";
    case ProresProfile.standard:
      return "2";
  }
}

/// Display label of `codec`.
string captionFromVideoCodec(VideoCodec codec) pure nothrow @safe @nogc {
  final switch (codec) {
    case VideoCodec.x264:
      return "x264";
    case VideoCodec.x265:
      return "x265";
    case VideoCodec.vp9:
      return "VP9";
    case VideoCodec.av1:
      return "AV1";
    case VideoCodec.prores:
      return "ProRes";
  }
}

/// Display label of `codec`.
string captionFromAudioCodec(AudioCodec codec) pure nothrow @safe @nogc {
  final switch (codec) {
    case AudioCodec.aac:
      return "AAC";
    case AudioCodec.opus:
      return "Opus";
    case AudioCodec.pcm:
      return "PCM";
    case AudioCodec.flac:
      return "FLAC";
  }
}

/// Display label of `profile`.
string captionFromProresProfile(
  ProresProfile profile
) pure nothrow @safe @nogc {
  final switch (profile) {
    case ProresProfile.lt:
      return "LT";
    case ProresProfile.proxy:
      return "Proxy";
    case ProresProfile.standard:
      return "Standard";
  }
}

/// CRF range and default for `codec`; `hasCrf` is false for ProRes.
VideoQualityRange videoQualityRange(
  VideoCodec codec
) pure nothrow @safe @nogc {
  final switch (codec) {
    case VideoCodec.x264:
      return VideoQualityRange(true, 0, 51, 23);
    case VideoCodec.x265:
      return VideoQualityRange(true, 0, 51, 28);
    case VideoCodec.vp9:
      return VideoQualityRange(true, 0, 63, 31);
    case VideoCodec.av1:
      return VideoQualityRange(true, 0, 63, 31);
    case VideoCodec.prores:
      return VideoQualityRange(false, 0, 0, 0);
  }
}

/// Default bitrate in kbit/s for `codec`, or 0 for lossless codecs.
int audioBitrateDefault(AudioCodec codec) pure nothrow @safe @nogc {
  final switch (codec) {
    case AudioCodec.aac:
      return 128;
    case AudioCodec.opus:
      return 96;
    case AudioCodec.pcm:
      return 0;
    case AudioCodec.flac:
      return 0;
  }
}

/// Clamps `value` to the valid CRF range of `codec`.
int clampVideoCrf(VideoCodec codec, int value) pure nothrow @safe @nogc {
  import std.algorithm : clamp;

  const range = videoQualityRange(codec);
  if (!range.hasCrf) {
    return 0;
  }
  return clamp(value, range.minCrf, range.maxCrf);
}

/// Clamps `kbps` to `[minAudioBitrateKbps, maxAudioBitrateKbps]`.
int clampAudioBitrate(int kbps) pure nothrow @safe @nogc {
  import std.algorithm : clamp;

  return clamp(kbps, minAudioBitrateKbps, maxAudioBitrateKbps);
}

/// Turn of the rotate filter of a re-encoded export.
enum RotateAngle {
  cw90,
  half180,
  ccw90,
}

/// True when turning by `angle` swaps the frame width and height.
bool isQuarterTurn(RotateAngle angle) pure nothrow @safe @nogc {
  return angle != RotateAngle.half180;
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
  /// When true, stream-copies the source audio, trimmed to the range, and
  /// re-encodes only the video. Ignored without video or kept audio.
  bool copyAudio;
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
  /// When true, mirrors the video left to right, after any turn.
  bool flipHorizontal;
  /// When true, mirrors the video top to bottom, after any turn.
  bool flipVertical;
  /// When true, turns the (cropped) video by `rotateAngle`.
  bool rotateEnabled;
  RotateAngle rotateAngle;
  /// When true, explicitly selects `videoCodec` and its quality/profile flags.
  bool videoCodecEnabled;
  VideoCodec videoCodec = VideoCodec.x264;
  /// CRF quality value when `videoCodecEnabled` and the codec uses CRF.
  int videoCrf = 23;
  /// Profile emitted when `videoCodecEnabled` and `videoCodec == prores`.
  ProresProfile proresProfile = ProresProfile.lt;
  /// When true, explicitly selects `audioCodec` and its bitrate flag.
  bool audioCodecEnabled;
  AudioCodec audioCodec = AudioCodec.aac;
  /// Target audio bitrate in kbit/s for lossy codecs.
  int audioBitrateKbps = 128;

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

  /// Sets whether source audio is stream-copied instead of re-encoded.
  ref ReencodeRequest withCopyAudio(bool v) return {
    copyAudio = v;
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

  /// Sets the mirroring of the output.
  ref ReencodeRequest withFlip(bool horizontal, bool vertical) return {
    flipHorizontal = horizontal;
    flipVertical = vertical;
    return this;
  }

  /// Enables or disables turning the video by `angle`.
  ref ReencodeRequest withRotate(bool enabled, RotateAngle angle) return {
    rotateEnabled = enabled;
    rotateAngle = angle;
    return this;
  }

  /// Sets explicit video codec selection and CRF quality.
  ref ReencodeRequest withVideoCodec(
    bool enabled, VideoCodec codec, int crf
  ) return {
    videoCodecEnabled = enabled;
    videoCodec = codec;
    videoCrf = crf;
    return this;
  }

  /// Sets the ProRes profile used when `videoCodec == VideoCodec.prores`.
  ref ReencodeRequest withProresProfile(ProresProfile profile) return {
    proresProfile = profile;
    return this;
  }

  /// Sets explicit audio codec selection and bitrate in kbit/s.
  ref ReencodeRequest withAudioCodec(
    bool enabled, AudioCodec codec, int bitrateKbps
  ) return {
    audioCodecEnabled = enabled;
    audioCodec = codec;
    audioBitrateKbps = bitrateKbps;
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
  const bool wantCopy = req.copyAudio && req.keepAudio
    && req.mediaInfo.hasVideo() && req.mediaInfo.hasAudio();
  const string rejected = wantCopy ? codecRejectedByOutput(req) : "";
  AudioMode audio = AudioMode.encode;
  if (wantCopy && rejected.length == 0) {
    audio = coversWholeMedia(req.mediaInfo, range)
      ? AudioMode.copyWhole : AudioMode.copyTrimmed;
  }

  string[] argv = [
    "ffmpeg", "-y",
    "-ss", formatSecondsUs(range.startUs),
    "-i", req.inputPath,
  ];
  if (audio == AudioMode.copyTrimmed) {
    appendTrimmedAudioInput(argv, req.inputPath, range);
  }
  argv ~= ["-t", formatSecondsUs(durUs)];
  appendStreamMaps(argv, req, audio);
  appendCodecFlags(argv, req, audio);
  if (audio == AudioMode.copyTrimmed) {
    appendAudioTrim(argv, durUs);
  }
  appendVideoFilters(argv, req);
  appendFaststart(argv, req.outputPath);
  argv ~= req.outputPath;

  SmartCutPlan plan;
  plan.mode = SmartCutPlan.Mode.ffmpegDefaults;
  plan.outputPath = req.outputPath;
  if (rejected.length > 0) {
    plan.warnings ~= rejected
      ~ " audio cannot be copied into .webm; re-encoding audio";
  }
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

package(yvidtrim):

/// Appends `-vf` with crop, rotate, flips, scale and even-dimension pad, in
/// that order, for video. ffmpeg autorotates the input before the filters.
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
  if (req.rotateEnabled) {
    filters ~= rotateFilter(req.rotateAngle);
  }
  if (req.flipHorizontal) {
    filters ~= "hflip";
  }
  if (req.flipVertical) {
    filters ~= "vflip";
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

private:

/// How the kept audio of a video export reaches the output.
enum AudioMode {
  encode,
  /// Stream copy from the video's input.
  copyWhole,
  /// Stream copy from a second input, cut to the range.
  copyTrimmed,
}

/// Codec of the first audio stream the output container cannot take as a
/// stream copy; empty when all can. Only `.webm` is restricted.
string codecRejectedByOutput(in ReencodeRequest req) {
  import std.path : extension;
  import std.string : toLower;

  if (toLower(extension(req.outputPath)) != ".webm") {
    return "";
  }
  foreach (ref st; req.mediaInfo.streams) {
    if (st.kind != StreamKind.audio) {
      continue;
    }
    const string codec = toLower(st.codecName);
    if (codec != "opus" && codec != "vorbis") {
      return codec.length > 0 ? codec : "unknown";
    }
  }
  return "";
}

/// True when `range` keeps the media's duration, within half a frame.
bool coversWholeMedia(in MediaInfo info, in CutRange range) {
  const long slack = info.frameDurationUs / 2;
  return info.durationUs > 0 && range.startUs <= slack
    && range.endUs >= info.durationUs - slack;
}

/**
 * The source as a second input for the copied audio, with times moved so the
 * range starts at 0. It has no `-ss`: with stream copy that would start the
 * audio at the preceding video keyframe. Unlike the smart cut, the shift is
 * made on input, because the output `-t` is checked before the filters.
 */
void appendTrimmedAudioInput(
  ref string[] argv, string input, in CutRange range
) {
  argv ~= [
    "-itsoffset", "-" ~ formatSecondsUs(range.startUs),
    "-to", formatSecondsUs(range.endUs + 1_000_000),
    "-i", input,
  ];
}

/// Keeps the copied audio packets starting within `0`..`durUs`.
void appendAudioTrim(ref string[] argv, long durUs) {
  argv ~= [
    "-bsf:a",
    "noise=drop=lt(pts*tb\\,0)+gte(pts*tb\\," ~ formatSecondsUs(durUs) ~ ")",
  ];
}

/// Selects the streams to output; codec/quality flags are added separately.
void appendStreamMaps(
  ref string[] argv, in ReencodeRequest req, AudioMode audio
) {
  if (!req.mediaInfo.hasVideo()) {
    argv ~= ["-map", "0:a"];
    return;
  }
  argv ~= ["-map", "0:v:0"];
  if (!req.keepAudio) {
    argv ~= "-an";
  } else if (req.mediaInfo.hasAudio()) {
    argv ~= ["-map", audio == AudioMode.copyTrimmed ? "1:a?" : "0:a?"];
    if (audio != AudioMode.encode) {
      argv ~= ["-c:a", "copy"];
    }
  }
}

/// Appends explicit `-c:v`/`-c:a` and quality/profile/bitrate flags.
void appendCodecFlags(
  ref string[] argv, in ReencodeRequest req, AudioMode audio
) {
  import std.conv : to;

  if (req.mediaInfo.hasVideo() && req.videoCodecEnabled) {
    argv ~= ["-c:v", ffmpegVideoCodecName(req.videoCodec)];
    if (req.videoCodec == VideoCodec.prores) {
      argv ~= ["-profile:v", ffmpegProresProfileValue(req.proresProfile)];
    } else {
      const int crf = clampVideoCrf(req.videoCodec, req.videoCrf);
      argv ~= ["-crf", crf.to!string];
      if (req.videoCodec == VideoCodec.vp9) {
        argv ~= ["-b:v", "0"];
      }
    }
  }
  const bool encodeAudio = req.mediaInfo.hasAudio()
    && (!req.mediaInfo.hasVideo() || req.keepAudio)
    && audio == AudioMode.encode;
  if (encodeAudio && req.audioCodecEnabled) {
    argv ~= ["-c:a", ffmpegAudioCodecName(req.audioCodec)];
    if (audioBitrateDefault(req.audioCodec) > 0) {
      const int kbps = clampAudioBitrate(req.audioBitrateKbps);
      argv ~= ["-b:a", kbps.to!string ~ "k"];
    }
  }
}

/// Filter turning a frame by `angle`.
string rotateFilter(RotateAngle angle) nothrow @safe @nogc {
  final switch (angle) {
    case RotateAngle.cw90:
      return "transpose=1";
    case RotateAngle.half180:
      return "hflip,vflip";
    case RotateAngle.ccw90:
      return "transpose=2";
  }
}

version (unittest) {
  import yvidtrim.media.probe : StreamInfo;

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
  assert(extensionFromContainer(ReencodeContainer.mkv) == ".mkv");
  assert(extensionFromContainer(ReencodeContainer.mov) == ".mov");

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

  auto turnReq = makeRequest(makeInfo(true, true), "/o.mp4");
  turnReq.withRotate(false, RotateAngle.ccw90);
  assert(filtersOf(turnReq) == "");
  turnReq.withRotate(true, RotateAngle.cw90);
  assert(filtersOf(turnReq) == "transpose=1");
  turnReq.withRotate(true, RotateAngle.half180);
  assert(filtersOf(turnReq) == "hflip,vflip");
  turnReq.withRotate(true, RotateAngle.ccw90);
  assert(filtersOf(turnReq) == "transpose=2");
  turnReq.withRotate(false, RotateAngle.ccw90).withFlip(true, false);
  assert(filtersOf(turnReq) == "hflip");
  turnReq.withFlip(false, true);
  assert(filtersOf(turnReq) == "vflip");

  // The whole chain: crop, turn, flips, scale, pad.
  turnReq.withFlip(true, true).withRotate(true, RotateAngle.cw90)
    .withCrop(true, CropRect(5, 7, 641, 361))
    .withScale(true, ScaleSize(361, 641)).withScalePadEven(true);
  assert(filtersOf(turnReq) == "crop=641:361:5:7,transpose=1,hflip,vflip,"
    ~ "scale=361:641,setsar=1,pad=ceil(iw/2)*2:ceil(ih/2)*2");
  turnReq.withScale(false, ScaleSize(361, 641)).withCropPadEven(true);
  assert(filtersOf(turnReq) == "crop=641:361:5:7,transpose=1,hflip,vflip,"
    ~ "pad=ceil(iw/2)*2:ceil(ih/2)*2");
}

// Copied audio: whole media, trimmed range, and the .webm fallback.
unittest {
  import std.algorithm.searching : canFind;

  MediaInfo info = makeInfo(true, true);
  info.streams[1].codecName = "aac";

  auto whole = makeRequest(info, "/o.mp4");
  whole.withCopyAudio(true).withMarkInUs(0).withMarkOutUs(9_960_000);
  assert(buildReencodePlan(whole).steps[0].argv == [
    "ffmpeg", "-y", "-ss", "0.000000", "-i", "/v/in.mkv", "-t", "10.000000",
    "-map", "0:v:0", "-map", "0:a?", "-c:a", "copy",
    "-movflags", "+faststart", "/o.mp4",
  ]);

  auto trimmed = makeRequest(info, "/o.mp4");
  trimmed.withCopyAudio(true);
  assert(buildReencodePlan(trimmed).steps[0].argv == [
    "ffmpeg", "-y", "-ss", "1.000000", "-i", "/v/in.mkv",
    "-itsoffset", "-1.000000", "-to", "4.000000", "-i", "/v/in.mkv",
    "-t", "2.000000",
    "-map", "0:v:0", "-map", "1:a?", "-c:a", "copy",
    "-bsf:a", "noise=drop=lt(pts*tb\\,0)+gte(pts*tb\\,2.000000)",
    "-movflags", "+faststart", "/o.mp4",
  ]);

  // .webm takes neither AAC copy; it re-encodes the audio and warns.
  auto webm = makeRequest(info, "/o.webm");
  webm.withCopyAudio(true);
  const fallback = buildReencodePlan(webm);
  assert(fallback.warnings
    == ["aac audio cannot be copied into .webm; re-encoding audio"]);
  assert(!fallback.steps[0].argv.canFind("copy"));
  info.streams[1].codecName = "opus";
  webm.withMediaInfo(info);
  assert(buildReencodePlan(webm).warnings.length == 0);
  assert(buildReencodePlan(webm).steps[0].argv.canFind("copy"));

  // Dropped audio and audio-only media ignore the option.
  trimmed.withKeepAudio(false);
  assert(!buildReencodePlan(trimmed).steps[0].argv.canFind("copy"));
  auto audioOnly = makeRequest(makeInfo(false, true), "/o.mp4");
  audioOnly.withCopyAudio(true);
  assert(!buildReencodePlan(audioOnly).steps[0].argv.canFind("copy"));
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

// Explicit video/audio codec selection, CRF, ProRes profiles, and bitrates.
unittest {
  import std.algorithm.searching : canFind;

  auto mp4 = makeRequest(makeInfo(true, true), "/o.mp4");
  mp4.withVideoCodec(true, VideoCodec.x264, 23)
    .withAudioCodec(true, AudioCodec.aac, 128);
  assert(buildReencodePlan(mp4).steps[0].argv == [
    "ffmpeg", "-y", "-ss", "1.000000", "-i", "/v/in.mkv", "-t", "2.000000",
    "-map", "0:v:0", "-map", "0:a?",
    "-c:v", "libx264", "-crf", "23",
    "-c:a", "aac", "-b:a", "128k",
    "-movflags", "+faststart", "/o.mp4",
  ]);

  auto x265 = makeRequest(makeInfo(true, true), "/o.mp4");
  x265.withVideoCodec(true, VideoCodec.x265, 99);
  assert(canFind(buildReencodePlan(x265).steps[0].argv,
    ["-c:v", "libx265", "-crf", "51"]));

  auto vp9 = makeRequest(makeInfo(true, true), "/o.mkv");
  vp9.withVideoCodec(true, VideoCodec.vp9, 31)
    .withAudioCodec(true, AudioCodec.opus, 96);
  assert(buildReencodePlan(vp9).steps[0].argv == [
    "ffmpeg", "-y", "-ss", "1.000000", "-i", "/v/in.mkv", "-t", "2.000000",
    "-map", "0:v:0", "-map", "0:a?",
    "-c:v", "libvpx-vp9", "-crf", "31", "-b:v", "0",
    "-c:a", "libopus", "-b:a", "96k",
    "/o.mkv",
  ]);

  auto av1 = makeRequest(makeInfo(true, true), "/o.mkv");
  av1.withVideoCodec(true, VideoCodec.av1, 31)
    .withAudioCodec(true, AudioCodec.flac, 96);
  assert(canFind(buildReencodePlan(av1).steps[0].argv,
    ["-c:v", "libsvtav1", "-crf", "31", "-c:a", "flac"]));
  assert(!canFind(buildReencodePlan(av1).steps[0].argv, "-b:a"));

  auto mov = makeRequest(makeInfo(true, true), "/o.mov");
  mov.withVideoCodec(true, VideoCodec.prores, 23)
    .withProresProfile(ProresProfile.lt)
    .withAudioCodec(true, AudioCodec.pcm, 128);
  assert(buildReencodePlan(mov).steps[0].argv == [
    "ffmpeg", "-y", "-ss", "1.000000", "-i", "/v/in.mkv", "-t", "2.000000",
    "-map", "0:v:0", "-map", "0:a?",
    "-c:v", "prores_ks", "-profile:v", "1",
    "-c:a", "pcm_s16le",
    "-movflags", "+faststart", "/o.mov",
  ]);
  mov.withProresProfile(ProresProfile.proxy);
  assert(canFind(buildReencodePlan(mov).steps[0].argv, ["-profile:v", "0"]));
  mov.withProresProfile(ProresProfile.standard);
  assert(canFind(buildReencodePlan(mov).steps[0].argv, ["-profile:v", "2"]));

  // Copy audio takes precedence over explicit audio codec selection.
  MediaInfo info = makeInfo(true, true);
  info.streams[1].codecName = "aac";
  auto copy = makeRequest(info, "/o.mkv");
  copy.withCopyAudio(true).withAudioCodec(true, AudioCodec.opus, 96);
  const copyArgv = buildReencodePlan(copy).steps[0].argv;
  assert(canFind(copyArgv, ["-c:a", "copy"]));
  assert(!canFind(copyArgv, "libopus"));

  // Audio-only media ignores video codec flags and still applies audio codec.
  auto audioOnly = makeRequest(makeInfo(false, true), "/o.mkv");
  audioOnly.withVideoCodec(true, VideoCodec.av1, 31)
    .withAudioCodec(true, AudioCodec.opus, 96);
  const aoArgv = buildReencodePlan(audioOnly).steps[0].argv;
  assert(!canFind(aoArgv, "-c:v"));
  assert(canFind(aoArgv, ["-c:a", "libopus", "-b:a", "96k"]));

  // Container codec lists and defaults match plan.
  assert(isVideoCodecAllowed(ReencodeContainer.mp4, VideoCodec.x264));
  assert(!isVideoCodecAllowed(ReencodeContainer.mp4, VideoCodec.av1));
  assert(isVideoCodecAllowed(ReencodeContainer.mkv, VideoCodec.prores));
  assert(isVideoCodecAllowed(ReencodeContainer.mov, VideoCodec.prores));
  assert(!isVideoCodecAllowed(ReencodeContainer.mov, VideoCodec.av1));
  assert(isAudioCodecAllowed(ReencodeContainer.mkv, AudioCodec.opus));
  assert(isAudioCodecAllowed(ReencodeContainer.mkv, AudioCodec.pcm));
  assert(isAudioCodecAllowed(ReencodeContainer.mkv, AudioCodec.flac));
  assert(isAudioCodecAllowed(ReencodeContainer.mov, AudioCodec.pcm));
  assert(!isAudioCodecAllowed(ReencodeContainer.mov, AudioCodec.opus));
  assert(defaultVideoCodec(ReencodeContainer.mkv) == VideoCodec.av1);
  assert(defaultAudioCodec(ReencodeContainer.mkv) == AudioCodec.opus);
  assert(defaultVideoCodec(ReencodeContainer.mov) == VideoCodec.prores);
  assert(defaultAudioCodec(ReencodeContainer.mov) == AudioCodec.pcm);
}
