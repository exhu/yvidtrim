/**
 * Media container/stream probing, keyframe index lookup, and time formatting.
 */
module yvidtrim.media.probe;

import std.array : Appender;
import std.typecons : Nullable;
import yvidtrim.clibs.ffmpeg;
import yvidtrim.media.geometry : FrameSize, PixelAspect, squarePixelSize;

/// Kind of a media stream.
enum StreamKind {
  other,
  video,
  audio,
  subtitle,
}

/// Color matrix space for video streams.
enum ColorSpace {
  unknown,
  bt601,
  bt709,
  bt2020,
}

/// Color sample value range for video streams.
enum ColorRange {
  unknown,
  limited,
  full,
}

/// Metadata for a single media stream.
struct StreamInfo {
  int index;
  StreamKind kind;
  string codecName;
  string profileName;
  int level;
  long bitRate;
  int width;
  int height;
  int fpsNum;
  int fpsDen;
  int avgFpsNum;
  int avgFpsDen;
  string pixFmtName;
  ColorSpace colorSpace;
  ColorRange colorRange;
  string colorPrimaries;
  string colorTrc;
  string colorMatrix;
  int sampleRate;
  int channels;
  string channelLayout;
  string sampleFmtName;
  string language;
  bool isDefault;
  /// Clockwise degrees turning a stored frame upright: 0, 90, 180 or 270.
  int rotation;
  /// Shape of a stored pixel.
  PixelAspect sar;

  /// Stored size turned upright, as ffmpeg's filters receive it.
  FrameSize orientedSize() const pure nothrow @nogc @safe {
    return isSideways() ? FrameSize(height, width) : FrameSize(width, height);
  }

  /// Shape of a pixel of the upright frame.
  PixelAspect orientedSar() const pure nothrow @nogc @safe {
    return isSideways() ? sar.inverted() : sar;
  }

  /// Upright size in square pixels, as the video is shown.
  FrameSize displaySize() const pure nothrow @nogc @safe {
    return squarePixelSize(orientedSize(), orientedSar());
  }

private:
  bool isSideways() const pure nothrow @nogc @safe {
    return rotation % 180 != 0;
  }
}

/// Container and primary-stream metadata for a probed media file.
struct MediaInfo {
  string path;
  string formatName;
  long durationUs;
  long startTimeUs;
  long bitRate;
  int primaryVideoIndex = -1;
  int primaryAudioIndex = -1;
  long frameDurationUs = 40_000;
  long lastPositionUs;
  StreamInfo[] streams;

  /// True when the media contains a primary video stream.
  bool hasVideo() const {
    return primaryVideoIndex >= 0;
  }

  /// True when the media contains a primary audio stream.
  bool hasAudio() const {
    return primaryAudioIndex >= 0;
  }

  /// Pointer to the primary video stream, or null if none.
  const(StreamInfo)* primaryVideo() const {
    return streamAt(primaryVideoIndex);
  }

  /// Pointer to the primary audio stream, or null if none.
  const(StreamInfo)* primaryAudio() const {
    return streamAt(primaryAudioIndex);
  }

private:
  const(StreamInfo)* streamAt(int streamIndex) const {
    if (streamIndex < 0) {
      return null;
    }
    if (streamIndex < cast(int)streams.length
        && streams[streamIndex].index == streamIndex) {
      return &streams[streamIndex];
    }
    foreach (ref st; streams) {
      if (st.index == streamIndex) {
        return &st;
      }
    }
    return null;
  }
}

/**
 * Decode-order packet data of a keyframe. Leading pictures follow the
 * keyframe in decode order but precede it in presentation order (open GOP).
 */
struct KeyframePackets {
  /// Index of the keyframe among the video packets, in decode order.
  long packetIndex;
  /// Number of leading pictures.
  long leadingCount;
  /// Earliest leading picture timestamp; the keyframe's own when none.
  long leadingStartUs;
}

/// Sorted ascending index of video keyframe timestamps in microseconds.
struct KeyframeIndex {
  /// Wraps sorted ascending keyframe timestamps in microseconds.
  this(const(long)[] timestampsUs) {
    fTimestampsUs = timestampsUs;
  }

  /**
   * Adds the packet data of each keyframe (parallel to the timestamps) and
   * the video stream's packet count.
   */
  ref KeyframeIndex withPackets(
    const(KeyframePackets)[] packets,
    long packetCount
  ) return {
    assert(packets.length == fTimestampsUs.length,
      "packets must be parallel to the timestamps");
    fPackets = packets;
    fPacketCount = packetCount;
    return this;
  }

  /// Number of indexed keyframes.
  size_t length() const {
    return fTimestampsUs.length;
  }

  /// Underlying sorted keyframe timestamps in microseconds.
  const(long)[] timestampsUs() const {
    return fTimestampsUs;
  }

  /// True when keyframe packet data and the packet count are known.
  bool hasPackets() const {
    return fPacketCount > 0 && fPackets.length == fTimestampsUs.length;
  }

  /// Number of video packets; 0 when unknown.
  long getPacketCount() const {
    return fPacketCount;
  }

  /**
   * Packet data of the keyframe at exactly `keyUs`, or null when there is no
   * such keyframe or no packet data.
   */
  Nullable!KeyframePackets packetsOfKeyframe(long keyUs) const {
    const size_t idx = lowerBoundIndex(keyUs);
    if (!hasPackets() || idx >= fTimestampsUs.length
        || fTimestampsUs[idx] != keyUs) {
      return Nullable!KeyframePackets.init;
    }
    return Nullable!KeyframePackets(fPackets[idx]);
  }

  /**
   * Earliest keyframe at or after `targetUs - toleranceUs`, or null if none.
   */
  Nullable!long atOrAfter(long targetUs, long toleranceUs) const {
    const long tol = toleranceUs > 0 ? toleranceUs : 0;
    const long bound = targetUs > long.min + tol ? targetUs - tol : long.min;
    const size_t idx = lowerBoundIndex(bound);
    if (idx < fTimestampsUs.length) {
      return Nullable!long(fTimestampsUs[idx]);
    }
    return Nullable!long.init;
  }

  /**
   * Latest keyframe at or before `targetUs + toleranceUs`, or null if none.
   */
  Nullable!long atOrBefore(long targetUs, long toleranceUs) const {
    const long tol = toleranceUs > 0 ? toleranceUs : 0;
    const long bound = targetUs < long.max - tol ? targetUs + tol : long.max;
    const size_t idx = upperBoundIndex(bound);
    if (idx > 0) {
      return Nullable!long(fTimestampsUs[idx - 1]);
    }
    return Nullable!long.init;
  }

  /// Strictly next keyframe after `posUs`, or null if none.
  Nullable!long nextAfter(long posUs) const {
    const size_t idx = upperBoundIndex(posUs);
    if (idx < fTimestampsUs.length) {
      return Nullable!long(fTimestampsUs[idx]);
    }
    return Nullable!long.init;
  }

  /// Strictly previous keyframe before `posUs`, or null if none.
  Nullable!long prevBefore(long posUs) const {
    const size_t idx = lowerBoundIndex(posUs);
    if (idx > 0) {
      return Nullable!long(fTimestampsUs[idx - 1]);
    }
    return Nullable!long.init;
  }

private:
  const(long)[] fTimestampsUs;
  const(KeyframePackets)[] fPackets;
  long fPacketCount;

  size_t lowerBoundIndex(long val) const {
    size_t lo = 0;
    size_t hi = fTimestampsUs.length;
    while (lo < hi) {
      const size_t mid = lo + (hi - lo) / 2;
      if (fTimestampsUs[mid] < val) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  size_t upperBoundIndex(long val) const {
    size_t lo = 0;
    size_t hi = fTimestampsUs.length;
    while (lo < hi) {
      const size_t mid = lo + (hi - lo) / 2;
      if (fTimestampsUs[mid] <= val) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }
}

/// Result returned by `probeMediaFile`.
struct ProbeResult {
  bool ok;
  string errorMessage;
  MediaInfo info;
  KeyframeIndex keyframes;
}

/// Probes container metadata, streams, and video keyframes for `path`.
ProbeResult probeMediaFile(string path) {
  import std.string : toStringz;

  if (path.length == 0) {
    return ProbeResult(false, "Empty media path", MediaInfo.init,
      KeyframeIndex.init);
  }
  char[512] errBuf = '\0';
  auto probe = yvidtrim_ffmpeg_probe_open(
    path.toStringz(), errBuf.ptr, errBuf.length
  );
  if (probe is null) {
    const string err = stringFromChars(errBuf[]);
    const string msg = err.length > 0 ? err : "Failed to open media file";
    return ProbeResult(false, msg, MediaInfo.init, KeyframeIndex.init);
  }
  scope (exit) yvidtrim_ffmpeg_probe_close(probe);

  yvidtrim_ffmpeg_ContainerInfo cInfo;
  if (yvidtrim_ffmpeg_probe_container(probe, &cInfo) != 0) {
    return ProbeResult(false, "Failed to read container metadata",
      MediaInfo.init, KeyframeIndex.init);
  }
  MediaInfo info = buildMediaInfo(path, probe, cInfo);
  if (!info.hasVideo() && !info.hasAudio()) {
    return ProbeResult(false, "Media file contains no video or audio stream",
      info, KeyframeIndex.init);
  }
  KeyframeIndex kf = extractKeyframes(probe, info.primaryVideoIndex);
  return ProbeResult(true, "", info, kf);
}

/// Formats `us` as `HH:MM:SS:FF` using `frameDurationUs` (fallback 40 ms).
string formatTimecodeUs(long us, long frameDurationUs) {
  import std.format : format;

  const long clamped = us > 0 ? us : 0;
  const long fd = frameDurationUs > 0 ? frameDurationUs : 40_000;
  const long fps = fd <= 1_000_000 ? (1_000_000 + fd / 2) / fd : 1;
  long totalSec = clamped / 1_000_000;
  const long remUs = clamped % 1_000_000;
  long frame = fd <= 1_000_000 ? (remUs + fd / 2) / fd : 0;
  if (frame >= fps) {
    totalSec += frame / fps;
    frame = frame % fps;
  }
  const long hours = totalSec / 3600;
  const long mins = (totalSec % 3600) / 60;
  const long secs = totalSec % 60;
  return format("%02d:%02d:%02d:%02d", hours, mins, secs, frame);
}

/**
 * Seek target showing video frame `frame` (counted from 0) of `info`. Uses
 * the exact frame rate, as the rounded `frameDurationUs` drifts over long
 * media. The target is 1 ms past the frame start, so that a timestamp
 * rounded up by a coarse container time base still selects this frame.
 */
long seekUsFromFrame(in MediaInfo info, long frame) {
  import std.math : ceil;

  enum long slackUs = 1_000;
  double periodUs = info.frameDurationUs;
  const vid = info.primaryVideo();
  if (vid !is null && vid.avgFpsNum > 0 && vid.avgFpsDen > 0) {
    periodUs = 1e6 * vid.avgFpsDen / vid.avgFpsNum;
  } else if (vid !is null && vid.fpsNum > 0 && vid.fpsDen > 0) {
    periodUs = 1e6 * vid.fpsDen / vid.fpsNum;
  }
  return cast(long)ceil(frame * periodUs) + slackUs;
}

/// Formats `us` rounded to milliseconds as `HH:MM:SS.mmm`.
string formatTimestampMs(long us) {
  import std.format : format;

  const long clamped = us > 0 ? us : 0;
  const long totalMs = (clamped + 500) / 1_000;
  const long totalSec = totalMs / 1_000;
  const long ms = totalMs % 1_000;
  const long hours = totalSec / 3600;
  const long mins = (totalSec % 3600) / 60;
  const long secs = totalSec % 60;
  return format("%02d:%02d:%02d.%03d", hours, mins, secs, ms);
}

/// Formats container, keyframe, and stream metadata for the Media Info popup.
string formatMediaInfoText(in MediaInfo info, in KeyframeIndex kf) {
  import std.format : formattedWrite;

  Appender!string app;
  const string fmt = info.formatName.length > 0 ? info.formatName : "unknown";
  app.formattedWrite("File: %s\n", info.path);
  app.formattedWrite("Container: %s\n", fmt);
  app.formattedWrite("Duration: %s\n", formatTimestampMs(info.durationUs));
  app.formattedWrite("Bitrate: %s\n", formatBitRate(info.bitRate));
  if (info.hasVideo()) {
    app.formattedWrite("Keyframes: %s\n", kf.length());
  }
  foreach (ref st; info.streams) {
    app.put("\n");
    appendStreamSection(app, st, info);
  }
  return app.data;
}

private:

string stringFromChars(const(char)[] buf) {
  foreach (i, c; buf) {
    if (c == '\0') {
      return buf[0 .. i].idup;
    }
  }
  return buf.idup;
}

StreamKind mapStreamKind(yvidtrim_ffmpeg_StreamKind kind) {
  final switch (kind) {
    case yvidtrim_ffmpeg_StreamKind.other:
      return StreamKind.other;
    case yvidtrim_ffmpeg_StreamKind.video:
      return StreamKind.video;
    case yvidtrim_ffmpeg_StreamKind.audio:
      return StreamKind.audio;
    case yvidtrim_ffmpeg_StreamKind.subtitle:
      return StreamKind.subtitle;
  }
}

ColorSpace mapColorSpace(yvidtrim_ffmpeg_ColorSpace cs) {
  final switch (cs) {
    case yvidtrim_ffmpeg_ColorSpace.unknown:
      return ColorSpace.unknown;
    case yvidtrim_ffmpeg_ColorSpace.bt601:
      return ColorSpace.bt601;
    case yvidtrim_ffmpeg_ColorSpace.bt709:
      return ColorSpace.bt709;
    case yvidtrim_ffmpeg_ColorSpace.bt2020:
      return ColorSpace.bt2020;
  }
}

ColorRange mapColorRange(yvidtrim_ffmpeg_ColorRange cr) {
  final switch (cr) {
    case yvidtrim_ffmpeg_ColorRange.unknown:
      return ColorRange.unknown;
    case yvidtrim_ffmpeg_ColorRange.limited:
      return ColorRange.limited;
    case yvidtrim_ffmpeg_ColorRange.full:
      return ColorRange.full;
  }
}

StreamInfo convertStreamInfo(in yvidtrim_ffmpeg_StreamInfo raw) {
  StreamInfo st;
  st.index = raw.stream_index;
  st.kind = mapStreamKind(raw.kind);
  st.codecName = stringFromChars(raw.codec_name[]);
  st.profileName = stringFromChars(raw.profile_name[]);
  st.level = raw.level;
  st.bitRate = raw.bit_rate;
  st.width = raw.width;
  st.height = raw.height;
  st.fpsNum = raw.fps_num;
  st.fpsDen = raw.fps_den;
  st.avgFpsNum = raw.avg_fps_num;
  st.avgFpsDen = raw.avg_fps_den;
  st.pixFmtName = stringFromChars(raw.pix_fmt_name[]);
  st.colorSpace = mapColorSpace(raw.color_space);
  st.colorRange = mapColorRange(raw.color_range);
  st.colorPrimaries = stringFromChars(raw.color_primaries[]);
  st.colorTrc = stringFromChars(raw.color_trc[]);
  st.colorMatrix = stringFromChars(raw.color_matrix[]);
  st.sampleRate = raw.sample_rate;
  st.channels = raw.channels;
  st.channelLayout = stringFromChars(raw.channel_layout[]);
  st.sampleFmtName = stringFromChars(raw.sample_fmt_name[]);
  st.language = stringFromChars(raw.language[]);
  st.isDefault = raw.is_default != 0;
  st.rotation = raw.rotation;
  if (raw.sar_num > 0 && raw.sar_den > 0) {
    st.sar = PixelAspect(raw.sar_num, raw.sar_den);
  }
  return st;
}

long computeFrameDurationUs(const(StreamInfo)* vid) {
  if (vid is null) {
    return 40_000;
  }
  if (vid.avgFpsNum > 0 && vid.avgFpsDen > 0) {
    const long dur = (cast(long)vid.avgFpsDen * 1_000_000 + vid.avgFpsNum / 2)
      / vid.avgFpsNum;
    if (dur > 0) {
      return dur;
    }
  }
  if (vid.fpsNum > 0 && vid.fpsDen > 0) {
    const long dur = (cast(long)vid.fpsDen * 1_000_000 + vid.fpsNum / 2)
      / vid.fpsNum;
    if (dur > 0) {
      return dur;
    }
  }
  return 40_000;
}

MediaInfo buildMediaInfo(
  string path,
  const(yvidtrim_ffmpeg_Probe)* probe,
  in yvidtrim_ffmpeg_ContainerInfo cInfo
) {
  MediaInfo info;
  info.path = path;
  info.formatName = stringFromChars(cInfo.format_name[]);
  info.durationUs = cInfo.duration_us > 0 ? cInfo.duration_us : 0;
  info.startTimeUs = cInfo.start_time_us;
  info.bitRate = cInfo.bit_rate;
  info.primaryVideoIndex = cInfo.primary_video_index;
  info.primaryAudioIndex = cInfo.primary_audio_index;
  if (cInfo.stream_count > 0) {
    info.streams.reserve(cInfo.stream_count);
    foreach (i; 0 .. cInfo.stream_count) {
      yvidtrim_ffmpeg_StreamInfo raw;
      if (yvidtrim_ffmpeg_probe_stream(probe, i, &raw) == 0) {
        info.streams ~= convertStreamInfo(raw);
      }
    }
  }
  info.frameDurationUs = computeFrameDurationUs(info.primaryVideo());
  if (info.hasVideo()) {
    const long diff = info.durationUs - info.frameDurationUs;
    info.lastPositionUs = diff > 0 ? diff : 0;
  } else {
    info.lastPositionUs = info.durationUs;
  }
  return info;
}

KeyframeIndex extractKeyframes(yvidtrim_ffmpeg_Probe* probe, int videoIndex) {
  if (videoIndex < 0) {
    return KeyframeIndex.init;
  }
  yvidtrim_ffmpeg_Keyframe* keys = null;
  size_t count = 0;
  long packetCount = 0;
  if (yvidtrim_ffmpeg_probe_keyframes(
        probe, videoIndex, &keys, &count, &packetCount
      ) != 0) {
    return KeyframeIndex.init;
  }
  scope (exit) yvidtrim_ffmpeg_free_keyframes(keys);
  if (keys is null || count == 0) {
    return KeyframeIndex.init;
  }
  long[] pts = new long[count];
  KeyframePackets[] packets = new KeyframePackets[count];
  foreach (i, ref k; keys[0 .. count]) {
    pts[i] = k.pts_us;
    packets[i] = KeyframePackets(
      k.packet_index, k.leading_count, k.leading_start_us
    );
  }
  KeyframeIndex kf = KeyframeIndex(pts);
  kf.withPackets(packets, packetCount);
  return kf;
}

string formatBitRate(long bps) {
  import std.format : format;

  if (bps <= 0) {
    return "unknown";
  }
  if (bps >= 1_000_000) {
    return format("%.2f Mbps", bps / 1_000_000.0);
  }
  return format("%d kbps", (bps + 500) / 1_000);
}

string formatFps(int num, int den) {
  import std.format : format;

  if (num <= 0 || den <= 0) {
    return "unknown";
  }
  if (num % den == 0) {
    return format("%d", num / den);
  }
  return format("%.3f", cast(double)num / den);
}

string streamKindName(StreamKind kind) {
  final switch (kind) {
    case StreamKind.other:
      return "Other";
    case StreamKind.video:
      return "Video";
    case StreamKind.audio:
      return "Audio";
    case StreamKind.subtitle:
      return "Subtitle";
  }
}

string colorSpaceName(ColorSpace cs) {
  final switch (cs) {
    case ColorSpace.unknown:
      return "unknown";
    case ColorSpace.bt601:
      return "bt601";
    case ColorSpace.bt709:
      return "bt709";
    case ColorSpace.bt2020:
      return "bt2020";
  }
}

string colorRangeName(ColorRange cr) {
  final switch (cr) {
    case ColorRange.unknown:
      return "unknown";
    case ColorRange.limited:
      return "limited";
    case ColorRange.full:
      return "full";
  }
}

void appendVideoDetails(ref Appender!string app, in StreamInfo st) {
  import std.format : formattedWrite;

  const string fpsStr = st.avgFpsNum > 0 && st.avgFpsDen > 0
    ? formatFps(st.avgFpsNum, st.avgFpsDen)
    : formatFps(st.fpsNum, st.fpsDen);
  app.formattedWrite("  Resolution: %dx%d @ %s fps\n", st.width, st.height,
    fpsStr);
  const FrameSize shown = st.displaySize();
  app.formattedWrite("  Rotation: %d degrees clockwise\n", st.rotation);
  app.formattedWrite("  SAR: %d:%d, display size: %dx%d\n", st.sar.num,
    st.sar.den, shown.w, shown.h);
  if (st.pixFmtName.length > 0) {
    app.formattedWrite("  Pixel format: %s\n", st.pixFmtName);
  }
  if (st.colorSpace != ColorSpace.unknown
      || st.colorRange != ColorRange.unknown
      || st.colorPrimaries.length > 0
      || st.colorTrc.length > 0
      || st.colorMatrix.length > 0) {
    app.formattedWrite("  Color: %s, %s", colorSpaceName(st.colorSpace),
      colorRangeName(st.colorRange));
    if (st.colorPrimaries.length > 0) {
      app.formattedWrite(", primaries=%s", st.colorPrimaries);
    }
    if (st.colorTrc.length > 0) {
      app.formattedWrite(", trc=%s", st.colorTrc);
    }
    if (st.colorMatrix.length > 0) {
      app.formattedWrite(", matrix=%s", st.colorMatrix);
    }
    app.put("\n");
  }
}

void appendAudioDetails(ref Appender!string app, in StreamInfo st) {
  import std.format : formattedWrite;

  app.formattedWrite("  Audio: %d Hz, %d ch", st.sampleRate, st.channels);
  if (st.channelLayout.length > 0) {
    app.formattedWrite(" (%s)", st.channelLayout);
  }
  if (st.sampleFmtName.length > 0) {
    app.formattedWrite(", %s", st.sampleFmtName);
  }
  app.put("\n");
}

void appendStreamSection(
  ref Appender!string app,
  in StreamInfo st,
  in MediaInfo info
) {
  import std.format : formattedWrite;

  const bool isPrimary = st.index == info.primaryVideoIndex
    || st.index == info.primaryAudioIndex;
  app.formattedWrite("Stream #%d (%s)", st.index, streamKindName(st.kind));
  if (isPrimary) {
    app.put(" [primary]");
  }
  if (st.isDefault) {
    app.put(" [default]");
  }
  app.put("\n");
  const string codec = st.codecName.length > 0 ? st.codecName : "unknown";
  app.formattedWrite("  Codec: %s", codec);
  if (st.profileName.length > 0) {
    app.formattedWrite(" (%s)", st.profileName);
  }
  if (st.level >= 0) {
    app.formattedWrite(", level %d", st.level);
  }
  if (st.bitRate > 0) {
    app.formattedWrite(", %s", formatBitRate(st.bitRate));
  }
  app.put("\n");
  if (st.kind == StreamKind.video) {
    appendVideoDetails(app, st);
  } else if (st.kind == StreamKind.audio) {
    appendAudioDetails(app, st);
  }
  if (st.language.length > 0) {
    app.formattedWrite("  Language: %s\n", st.language);
  }
}

unittest {
  // Empty KeyframeIndex returns null for all lookups.
  KeyframeIndex empty;
  assert(empty.length() == 0);
  assert(empty.atOrAfter(0, 10_000).isNull);
  assert(empty.atOrBefore(0, 10_000).isNull);
  assert(empty.nextAfter(0).isNull);
  assert(empty.prevBefore(1_000_000).isNull);

  // Keyframe packet data is looked up by exact keyframe timestamp.
  assert(!empty.hasPackets());
  KeyframeIndex withPk = KeyframeIndex([0L, 2_000_000L]);
  assert(!withPk.hasPackets());
  assert(withPk.packetsOfKeyframe(0).isNull);
  withPk.withPackets(
    [KeyframePackets(0, 0, 0), KeyframePackets(46, 4, 1_840_000)], 100
  );
  assert(withPk.hasPackets());
  assert(withPk.getPacketCount() == 100);
  assert(withPk.packetsOfKeyframe(2_000_000).get
    == KeyframePackets(46, 4, 1_840_000));
  assert(withPk.packetsOfKeyframe(1_000_000).isNull);
  assert(withPk.packetsOfKeyframe(3_000_000).isNull);

  // Non-empty KeyframeIndex lookups and tolerance bounds.
  const KeyframeIndex kf = KeyframeIndex([0L, 2_000_000L, 4_000_000L]);
  assert(kf.length() == 3);
  assert(kf.atOrAfter(0, 0).get == 0);
  assert(kf.atOrAfter(2_010_000, 20_000).get == 2_000_000);
  assert(kf.atOrAfter(2_021_000, 20_000).get == 4_000_000);
  assert(kf.atOrAfter(4_021_000, 20_000).isNull);
  assert(kf.atOrAfter(4_020_000, 20_000).get == 4_000_000);
  assert(kf.atOrAfter(100_000, -5_000).get == 2_000_000);

  assert(kf.atOrBefore(4_000_000, 0).get == 4_000_000);
  assert(kf.atOrBefore(1_990_000, 20_000).get == 2_000_000);
  assert(kf.atOrBefore(1_979_000, 20_000).get == 0);
  assert(kf.atOrBefore(-50_000, 20_000).isNull);
  assert(kf.atOrBefore(10_000_000, 0).get == 4_000_000);

  assert(kf.nextAfter(-1).get == 0);
  assert(kf.nextAfter(0).get == 2_000_000);
  assert(kf.nextAfter(1_500_000).get == 2_000_000);
  assert(kf.nextAfter(2_000_000).get == 4_000_000);
  assert(kf.nextAfter(4_000_000).isNull);

  assert(kf.prevBefore(0).isNull);
  assert(kf.prevBefore(1).get == 0);
  assert(kf.prevBefore(2_000_000).get == 0);
  assert(kf.prevBefore(3_500_000).get == 2_000_000);
  assert(kf.prevBefore(5_000_000).get == 4_000_000);
}

unittest {
  // Timecode and millisecond timestamp formatting.
  assert(formatTimecodeUs(-500, 40_000) == "00:00:00:00");
  assert(formatTimecodeUs(0, 40_000) == "00:00:00:00");
  assert(formatTimecodeUs(40_000, 40_000) == "00:00:00:01");
  assert(formatTimecodeUs(960_000, 40_000) == "00:00:00:24");
  assert(formatTimecodeUs(999_999, 40_000) == "00:00:01:00");
  assert(formatTimecodeUs(1_000_000, 40_000) == "00:00:01:00");
  assert(formatTimecodeUs(3_661_500_000, 40_000) == "01:01:01:13");
  assert(formatTimecodeUs(500_000, 0) == "00:00:00:13");
  assert(formatTimecodeUs(33_333, 33_333) == "00:00:00:01");

  assert(formatTimestampMs(-1) == "00:00:00.000");
  assert(formatTimestampMs(0) == "00:00:00.000");
  assert(formatTimestampMs(1_234_499) == "00:00:01.234");
  assert(formatTimestampMs(1_234_500) == "00:00:01.235");
  assert(formatTimestampMs(3_723_045_000) == "01:02:03.045");
}

unittest {
  import std.algorithm : canFind;

  StreamInfo vid;
  vid.index = 0;
  vid.kind = StreamKind.video;
  vid.codecName = "h264";
  vid.profileName = "High";
  vid.level = 40;
  vid.bitRate = 2_500_000;
  vid.width = 1920;
  vid.height = 1080;
  vid.avgFpsNum = 24_000;
  vid.avgFpsDen = 1_001;
  vid.pixFmtName = "yuv420p";
  vid.colorSpace = ColorSpace.bt709;
  vid.colorRange = ColorRange.limited;
  vid.colorPrimaries = "bt709";
  vid.colorTrc = "bt709";
  vid.colorMatrix = "bt709";
  vid.isDefault = true;

  StreamInfo aud;
  aud.index = 1;
  aud.kind = StreamKind.audio;
  aud.codecName = "aac";
  aud.profileName = "LC";
  aud.level = -99;
  aud.bitRate = 128_000;
  aud.sampleRate = 48_000;
  aud.channels = 2;
  aud.channelLayout = "stereo";
  aud.sampleFmtName = "fltp";
  aud.language = "eng";
  aud.isDefault = true;

  StreamInfo sub;
  sub.index = 2;
  sub.kind = StreamKind.subtitle;
  sub.codecName = "subrip";
  sub.level = -99;
  sub.language = "spa";

  // Video + audio + subtitle.
  MediaInfo vaInfo;
  vaInfo.path = "/tmp/clip.mp4";
  vaInfo.formatName = "mov,mp4";
  vaInfo.durationUs = 10_000_000;
  vaInfo.bitRate = 2_650_000;
  vaInfo.primaryVideoIndex = 0;
  vaInfo.primaryAudioIndex = 1;
  vaInfo.streams = [vid, aud, sub];
  assert(vaInfo.hasVideo() && vaInfo.hasAudio());
  assert(vaInfo.primaryVideo().codecName == "h264");
  assert(vaInfo.primaryAudio().codecName == "aac");

  const KeyframeIndex kf = KeyframeIndex([0L, 5_000_000L]);
  const string vaText = formatMediaInfoText(vaInfo, kf);
  assert(vaText.canFind("/tmp/clip.mp4"));
  assert(vaText.canFind("mov,mp4"));
  assert(vaText.canFind("00:00:10.000"));
  assert(vaText.canFind("2.65 Mbps"));
  assert(vaText.canFind("Keyframes: 2"));
  assert(vaText.canFind("1920x1080"));
  assert(vaText.canFind("23.976 fps"));
  assert(vaText.canFind("yuv420p"));
  assert(vaText.canFind("Rotation: 0 degrees clockwise"));
  assert(vaText.canFind("SAR: 1:1, display size: 1920x1080"));

  // A sideways anamorphic stream is shown swapped and stretched.
  StreamInfo turned = vid;
  turned.width = 720;
  turned.height = 576;
  turned.rotation = 90;
  turned.sar = PixelAspect(16, 15);
  assert(turned.orientedSize() == FrameSize(576, 720));
  assert(turned.orientedSar() == PixelAspect(15, 16));
  assert(turned.displaySize() == FrameSize(576, 768));
  MediaInfo turnedInfo;
  turnedInfo.primaryVideoIndex = 0;
  turnedInfo.streams = [turned];
  const string turnedText =
    formatMediaInfoText(turnedInfo, KeyframeIndex.init);
  assert(turnedText.canFind("Resolution: 720x576"));
  assert(turnedText.canFind("Rotation: 90 degrees clockwise"));
  assert(turnedText.canFind("SAR: 16:15, display size: 576x768"));
  assert(vaText.canFind("bt709, limited"));
  assert(vaText.canFind("48000 Hz, 2 ch (stereo)"));
  assert(vaText.canFind("Stream #2 (Subtitle)"));
  assert(vaText.canFind("spa"));

  // Video-only.
  MediaInfo voInfo;
  voInfo.path = "/tmp/silent.mkv";
  voInfo.formatName = "matroska";
  voInfo.durationUs = 5_000_000;
  voInfo.primaryVideoIndex = 0;
  voInfo.streams = [vid];
  assert(voInfo.hasVideo() && !voInfo.hasAudio());
  assert(voInfo.primaryAudio() is null);
  const string voText = formatMediaInfoText(voInfo, kf);
  assert(voText.canFind("Keyframes: 2"));
  assert(!voText.canFind("(Audio)"));

  // Audio-only.
  MediaInfo aoInfo;
  aoInfo.path = "/tmp/track.m4a";
  aoInfo.formatName = "m4a";
  aoInfo.durationUs = 3_000_000;
  aoInfo.bitRate = 128_000;
  aoInfo.primaryAudioIndex = 1;
  aoInfo.streams = [aud];
  assert(!aoInfo.hasVideo() && aoInfo.hasAudio());
  assert(aoInfo.primaryVideo() is null);
  assert(aoInfo.primaryAudio().index == 1);
  const string aoText = formatMediaInfoText(aoInfo, KeyframeIndex.init);
  assert(!aoText.canFind("Keyframes:"));
  assert(aoText.canFind("128 kbps"));
  assert(aoText.canFind("48000 Hz, 2 ch"));
}

unittest {
  // Empty and invalid file paths return failure ProbeResult cleanly.
  const ProbeResult emptyRes = probeMediaFile("");
  assert(!emptyRes.ok);
  assert(emptyRes.errorMessage.length > 0);

  const ProbeResult res = probeMediaFile("/nonexistent/yvidtrim_missing.mp4");
  assert(!res.ok);
  assert(res.errorMessage.length > 0);
}
