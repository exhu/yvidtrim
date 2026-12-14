/**
 * Threaded FFmpeg frame/audio source and playback session host.
 */
module yvidtrim.media.player;

import core.atomic : atomicLoad, atomicStore;
import core.thread : Thread;
import core.time : msecs;
import yguilib.events.app_event : AppEvent, ViewAppEventBuilder;
import yguilib.events.event_id : EventId;
import yguilib.uisystem : UiSystem;
import yguilib.video.frame : VideoFrame, VideoFrameStorage,
  VideoPixelFormat, VideoPlane, YuvMatrix, YuvRange;
import yguilib.video.frame_queue : VideoFrameQueue;
import yguilib.video.producer : DecodeStatus, FrameSource, VideoProducer;
import yguilib.widgets.widget : Widget;
import yguilib.widgets.video_comp : VideoOrientation, VideoStream,
  notifyVideoClockChanged;
import yvidtrim.clibs.ffmpeg;
import yvidtrim.clibs.sdl3;
import yvidtrim.media.audio_clock : AudioClockParams, AudioMasterClock,
  AudioSink, SdlAudioSink;
import yvidtrim.media.probe : KeyframeIndex, MediaInfo, StreamInfo;

/// Audio lead cap (us) for audio-only back-pressure before sleeping.
enum long audioLeadBackpressureUs = 250_000;

/// Audio lead safety cap (us) for video+audio media after a video frame.
enum long audioLeadCapWithVideoUs = 2_000_000;

/// Audio lead safety cap (us) for video+audio media before first seek frame.
enum long audioLeadInitialVideoCapUs = 4_000_000;

/// Thread-safe `FrameSource` wrapping `yvidtrim_ffmpeg_Player` and audio clock.
final class FfmpegFrameSource : FrameSource {
public:
  @disable this();

  /**
   * Creates a frame source owning `player` (non-null) and feeding decoded PCM
   * into `audioClock` (non-null).
   */
  this(yvidtrim_ffmpeg_Player* player, AudioMasterClock audioClock) {
    assert(player !is null, "player must not be null");
    assert(audioClock !is null, "audioClock must not be null");
    fPlayer = player;
    fAudioClock = audioClock;
    fHasVideo = yvidtrim_ffmpeg_player_hw_status(fPlayer, null, 0)
      != yvidtrim_ffmpeg_HwStatus.swNoVideo;
    fWorkerAudioGen = fAudioClock.getGeneration();
    atomicStore(fAudioEnabled, true);
    atomicStore(fKeyframeOnly, false);
    logHwStatusChange();
  }

  invariant {
    assert(fAudioClock !is null);
  }

  /// True when seeks skip non-keyframes. Thread-safe.
  bool getKeyframeOnly() const {
    return atomicLoad(fKeyframeOnly);
  }

  /// Sets keyframe-only seek mode for subsequent `seek()` calls. Thread-safe.
  void setKeyframeOnly(bool enabled) {
    atomicStore(fKeyframeOnly, enabled);
  }

  /// True when audio packet decoding is enabled. Thread-safe.
  bool getAudioEnabled() const {
    return atomicLoad(fAudioEnabled);
  }

  /// Enables or disables audio decoding on the worker. Thread-safe.
  void setAudioEnabled(bool enabled) {
    atomicStore(fAudioEnabled, enabled);
  }

  /**
   * Sets the video codec name shown in the VAAPI decode log line; call
   * before the producer thread starts.
   */
  void setVideoCodecName(string name) {
    fVideoCodecName = name;
  }

  /// True while the underlying FFmpeg player handle is open.
  bool isOpen() const {
    return fPlayer !is null;
  }

  /// Repositions the decoder to `ptsUs` using the active keyframe mode.
  void seek(long ptsUs) {
    if (fPlayer is null) {
      return;
    }
    const bool kfOnly = atomicLoad(fKeyframeOnly);
    const bool wantAudio = effectiveAudioEnabled(kfOnly);
    syncAudioFlag(wantAudio);
    fDeliveredVideoSinceSeek = false;
    fDecodedAudioSinceSeek = false;
    fWorkerAudioGen = fAudioClock.getGeneration();
    fAudioClock.clearBufferedForGeneration(fWorkerAudioGen);
    yvidtrim_ffmpeg_player_seek(fPlayer, ptsUs, kfOnly ? 1 : 0);
  }

  /**
   * Decodes one video frame or audio chunk with a 15 ms budget. Audio-only
   * streams throttle at 250 ms; video+audio streams are paced by the video
   * frame queue with higher audio safety caps so decoder pipeline delay never
   * deadlocks paused startup or seeking.
   */
  DecodeStatus next(ref VideoFrame f) {
    if (fPlayer is null) {
      return DecodeStatus.failed;
    }
    const bool wantAudio = effectiveAudioEnabled(atomicLoad(fKeyframeOnly));
    syncAudioFlag(wantAudio);
    if (wantAudio && shouldThrottleAudio()) {
      Thread.sleep(5.msecs);
      return DecodeStatus.again;
    }

    yvidtrim_ffmpeg_StepResult res;
    const int rc = yvidtrim_ffmpeg_player_step(fPlayer, 15, &res);
    logAudioSkips();
    if (rc != 0 || res.kind == yvidtrim_ffmpeg_StepKind.error) {
      logDecodeFailure(res);
      return DecodeStatus.failed;
    }
    return handleStepResult(res, wantAudio, f);
  }

  /**
   * Closes the FFmpeg player handle (idempotent). Caller must stop the
   * owning `VideoProducer` before calling `close()`.
   */
  void close() {
    if (fPlayer !is null) {
      yvidtrim_ffmpeg_player_close(fPlayer);
      fPlayer = null;
    }
  }

private:
  yvidtrim_ffmpeg_Player* fPlayer;
  AudioMasterClock fAudioClock;
  const bool fHasVideo;
  shared bool fKeyframeOnly;
  shared bool fAudioEnabled;
  bool fLastAudioEnabled = true;
  bool fDeliveredVideoSinceSeek;
  /// True once an audio chunk was decoded since the last seek (or open).
  bool fDecodedAudioSinceSeek;
  uint fWorkerAudioGen;
  string fVideoCodecName;
  yvidtrim_ffmpeg_HwStatus fLoggedHwStatus = yvidtrim_ffmpeg_HwStatus.pending;

  bool effectiveAudioEnabled(bool kfOnly) const {
    return atomicLoad(fAudioEnabled) && !(fHasVideo && kfOnly);
  }

  bool shouldThrottleAudio() {
    const long capUs = fHasVideo
      ? (fDeliveredVideoSinceSeek
          ? audioLeadCapWithVideoUs
          : audioLeadInitialVideoCapUs)
      : audioLeadBackpressureUs;
    return fAudioClock.getQueuedUs() > capUs;
  }

  /**
   * Logs the decode backend at `info` level when it has settled (not
   * pending) and differs from the last logged status.
   */
  void logHwStatusChange() {
    import std.logger : info;

    char[160] detail = '\0';
    const yvidtrim_ffmpeg_HwStatus st = yvidtrim_ffmpeg_player_hw_status(
      fPlayer, detail.ptr, detail.length
    );
    if (st == yvidtrim_ffmpeg_HwStatus.pending || st == fLoggedHwStatus) {
      return;
    }
    fLoggedHwStatus = st;
    string text = stringFromChars(detail[]);
    if (st == yvidtrim_ffmpeg_HwStatus.vaapi && fVideoCodecName.length > 0) {
      text = fVideoCodecName ~ " via " ~ text;
    }
    info(describeHwStatus(st, text));
  }

  /**
   * Logs audio packets the decoder skipped as invalid data. Skips before
   * the first decoded audio chunk after a seek are expected (a seek can land
   * inside a split frame, e.g. AC3 in AVI) and go to `trace`; later ones
   * hint at a damaged stream and go to `warning`.
   */
  void logAudioSkips() {
    import std.logger : trace, warning;

    char[128] detail = '\0';
    const int skipped = yvidtrim_ffmpeg_player_take_audio_skips(
      fPlayer, detail.ptr, detail.length
    );
    if (skipped <= 0) {
      return;
    }
    const string reason = stringFromChars(detail[]);
    if (fDecodedAudioSinceSeek) {
      warning("Skipped ", skipped, " invalid audio packet(s): ", reason);
    } else {
      trace("Skipped ", skipped, " invalid audio packet(s) after seek: ",
        reason);
    }
  }

  /// Logs (error) the reason of a failed decode step, which ends playback.
  static void logDecodeFailure(in yvidtrim_ffmpeg_StepResult res) {
    import std.logger : error;

    const string reason = stringFromChars(res.err_msg[]);
    error("Decoding stopped: ",
      reason.length > 0 ? reason : "unknown decoder error");
  }

  void syncAudioFlag(bool wantAudio) {
    if (wantAudio != fLastAudioEnabled) {
      fLastAudioEnabled = wantAudio;
      yvidtrim_ffmpeg_player_set_audio_enabled(fPlayer, wantAudio ? 1 : 0);
    }
  }

  DecodeStatus handleStepResult(
    in yvidtrim_ffmpeg_StepResult res,
    bool wantAudio,
    ref VideoFrame f
  ) {
    final switch (res.kind) {
      case yvidtrim_ffmpeg_StepKind.again:
        return DecodeStatus.again;
      case yvidtrim_ffmpeg_StepKind.video:
        fDeliveredVideoSinceSeek = true;
        logHwStatusChange();
        populateVideoFrame(res, f);
        return DecodeStatus.frame;
      case yvidtrim_ffmpeg_StepKind.audio:
        fDecodedAudioSinceSeek = true;
        if (wantAudio && res.samples_ptr !is null && res.byte_count > 0) {
          const auto ptr = cast(const(ubyte)*)res.samples_ptr;
          fAudioClock.pushPcmForGeneration(
            res.pts_us,
            ptr[0 .. cast(size_t)res.byte_count],
            fWorkerAudioGen
          );
        }
        return DecodeStatus.again;
      case yvidtrim_ffmpeg_StepKind.eof:
        fAudioClock.notifyAudioEofForGeneration(fWorkerAudioGen);
        return DecodeStatus.endOfStream;
      case yvidtrim_ffmpeg_StepKind.error:
        return DecodeStatus.failed;
    }
  }
}

/// Host interface driven by `ShuttleController` on the GUI thread.
interface TransportHost {
  /// Seeks to `targetUs`; `keyframeOnly` requests keyframe-only decode.
  /// Returns the new pending queue generation.
  uint seek(long targetUs, bool keyframeOnly);

  /// Resumes playback clock advancement.
  void play();

  /// Pauses playback clock advancement.
  void pause();

  /// Sets positive playback rate `r` (> 0).
  void setPlaybackRate(float r);

  /// Enables or mutes audio decoding.
  void setAudioEnabled(bool enabled);

  /// Mutes or unmutes audio output gain without stopping clock sync.
  void setMuted(bool enabled);

  /// Returns current playback clock time in microseconds.
  long getClockNowUs();

  /// Notifies the video stream/widget that the clock state changed.
  void notifyClockChanged();
}

/// Fluent parameters for opening a `PlayerSession`.
struct PlayerSessionParams {
  /// UI system used to post EOS events (non-null).
  UiSystem ui;
  /// Probed container and stream metadata.
  MediaInfo mediaInfo;
  /// Indexed video keyframes.
  KeyframeIndex keyframes;
  /// Video surface widget notified on clock changes (@nullable).
  Widget videoWidget;
  /**
   * Optional worker-thread EOS callback (@nullable). When null and `eosEvent`
   * is not null, `PlayerSession` posts `eosEvent` via `ui.sendAppEvent`.
   */
  void delegate(uint generation, bool failed) nothrow onEos;
  /// Event id posted via `ui.sendAppEvent` on EOS when `onEos` is null.
  EventId eosEvent;
  /// Forces software video decoding (VAAPI is tried otherwise).
  bool swDecode;

  /// Sets the UI system (non-null).
  ref PlayerSessionParams withUi(UiSystem v) return {
    ui = v;
    return this;
  }

  /// Sets the probed media metadata.
  ref PlayerSessionParams withMediaInfo(MediaInfo v) return {
    mediaInfo = v;
    return this;
  }

  /// Sets the keyframe index.
  ref PlayerSessionParams withKeyframes(KeyframeIndex v) return {
    keyframes = v;
    return this;
  }

  /// Sets the optional video surface widget (`@nullable`).
  ref PlayerSessionParams withVideoWidget(Widget v) return {
    videoWidget = v;
    return this;
  }

  /// Sets the optional EOS callback (`@nullable`).
  ref PlayerSessionParams withOnEos(
    void delegate(uint generation, bool failed) nothrow cb
  ) return {
    onEos = cb;
    return this;
  }

  /// Sets the event id posted via `ui.sendAppEvent` when `onEos` is null.
  ref PlayerSessionParams withEosEvent(EventId v) return {
    eosEvent = v;
    return this;
  }

  /// Sets whether software video decoding is forced.
  ref PlayerSessionParams withSwDecode(bool v) return {
    swDecode = v;
    return this;
  }
}

/**
 * Owns the active media playback pipeline (FFmpeg player, SDL audio sink,
 * `AudioMasterClock`, `VideoFrameQueue`, `VideoProducer`, and `VideoStream`).
 */
final class PlayerSession : TransportHost {
public:
  @disable this();

  /**
   * Opens the media player and SDL audio stream (falling back to silent clock
   * when video-only or no audio device is available) and starts decoding at 0.
   */
  this(ref PlayerSessionParams params) {
    assert(params.ui !is null, "ui must not be null");
    fUi = params.ui;
    fMediaInfo = params.mediaInfo;
    fKeyframes = params.keyframes;
    fVideoWidget = params.videoWidget;
    fOnEos = params.onEos;
    fEosEvent = params.eosEvent;

    yvidtrim_ffmpeg_Player* rawPlayer = openFfmpegPlayer(
      fMediaInfo, params.swDecode
    );
    scope (failure) yvidtrim_ffmpeg_player_close(rawPlayer);

    fQueue = new VideoFrameQueue(6);
    fClock = createAudioClock(fMediaInfo, fHasAudioSink);
    fSource = new FfmpegFrameSource(rawPlayer, fClock);
    const StreamInfo* vid = fMediaInfo.primaryVideo();
    if (vid !is null) {
      fSource.setVideoCodecName(vid.codecName);
    }
    fSource.setAudioEnabled(fMediaInfo.hasAudio());
    fStream = new VideoStream(fQueue, fClock);
    if (vid !is null) {
      fStream.orientation =
        VideoOrientation(vid.rotation / 90, vid.sar.ratio());
    }
    fProducer = new VideoProducer(fQueue, fSource, &handleProducerEnd);
    fPendingGeneration = fQueue.getGeneration();
    fProducer.start(0);
  }

  invariant {
    assert(fUi !is null);
    assert(fQueue !is null);
    assert(fClock !is null);
    assert(fSource !is null);
    assert(fStream !is null);
    assert(fProducer !is null);
  }

  /// Probed media metadata for this session.
  ref const(MediaInfo) getMediaInfo() const return {
    return fMediaInfo;
  }

  /// Keyframe index for this session.
  ref const(KeyframeIndex) getKeyframes() const return {
    return fKeyframes;
  }

  /// Bounded decoded video frame queue.
  VideoFrameQueue getQueue() {
    return fQueue;
  }

  /// Audio-master playback clock (or silent fallback).
  AudioMasterClock getClock() {
    return fClock;
  }

  /// FFmpeg frame source driven by the producer thread.
  FfmpegFrameSource getSource() {
    return fSource;
  }

  /// Background decoder worker.
  VideoProducer getProducer() {
    return fProducer;
  }

  /// Video stream bound to `getQueue()` and `getClock()`.
  VideoStream getStream() {
    return fStream;
  }

  /// Current pending queue generation after the last seek or open.
  uint getPendingGeneration() const {
    return fPendingGeneration;
  }

  /// True once `close()` has been called.
  bool isClosed() const {
    return fClosed;
  }

  /// True when an SDL audio output stream was opened successfully.
  bool hasAudioSink() const {
    return fHasAudioSink;
  }

  /// Sets or clears the video widget notified on clock changes (`@nullable`).
  void setVideoWidget(Widget w) {
    fVideoWidget = w;
  }

  /// Flushes queue, moves clock, updates seek mode, wakes producer, notifies.
  /// Returns the new pending queue generation.
  uint seek(long targetUs, bool keyframeOnly) {
    if (fClosed) {
      return fPendingGeneration;
    }
    const long clamped = targetUs < 0 ? 0 : targetUs;
    const uint gen = fQueue.flush();
    fClock.seekTo(clamped);
    fSource.setKeyframeOnly(keyframeOnly);
    fProducer.seek(clamped, gen);
    fPendingGeneration = gen;
    notifyClockChanged();
    return gen;
  }

  /// Resumes the playback clock and notifies the video widget/stream.
  void play() {
    if (fClosed) {
      return;
    }
    fClock.resume();
    notifyClockChanged();
  }

  /// Pauses the playback clock and notifies the video widget/stream.
  void pause() {
    if (fClosed) {
      return;
    }
    fClock.pause();
    notifyClockChanged();
  }

  /// Sets positive playback rate `r` (> 0) and notifies the video widget.
  void setPlaybackRate(float r) {
    assert(r > 0.0f, "playbackRate must be positive");
    if (fClosed) {
      return;
    }
    fClock.setRate(r);
    notifyClockChanged();
  }

  /// Enables or mutes audio decoding on the worker thread.
  void setAudioEnabled(bool enabled) {
    if (fClosed) {
      return;
    }
    fSource.setAudioEnabled(enabled);
  }

  /// True while audio output is muted.
  bool isMuted() {
    return fClock.isMuted();
  }

  /// Mutes or unmutes audio output gain without stopping clock sync.
  void setMuted(bool enabled) {
    if (fClosed) {
      return;
    }
    fClock.setMuted(enabled);
  }

  /// Current media clock timestamp in microseconds.
  long getClockNowUs() {
    return fClock.getNowUs();
  }

  /// Marks the stream clock as changed and schedules a visual update if bound.
  void notifyClockChanged() {
    if (fVideoWidget !is null
        && fVideoWidget.components.videoSurface !is null) {
      notifyVideoClockChanged(fVideoWidget);
    } else {
      fStream.clockChanged();
    }
  }

  /// Stops producer, closes queue, closes audio sink, and frees player.
  void close() {
    if (fClosed) {
      return;
    }
    fClosed = true;
    fProducer.stop();
    fQueue.close();
    fClock.close();
    fSource.close();
  }

private:
  UiSystem fUi;
  MediaInfo fMediaInfo;
  KeyframeIndex fKeyframes;
  Widget fVideoWidget;
  void delegate(uint generation, bool failed) nothrow fOnEos;
  EventId fEosEvent;
  VideoFrameQueue fQueue;
  AudioMasterClock fClock;
  FfmpegFrameSource fSource;
  VideoStream fStream;
  VideoProducer fProducer;
  uint fPendingGeneration;
  bool fHasAudioSink;
  bool fClosed;

  void handleProducerEnd(uint generation, bool failed) nothrow {
    if (fOnEos !is null) {
      fOnEos(generation, failed);
      return;
    }
    if (fEosEvent.isNull) {
      return;
    }
    try {
      import yguilib.video.frame : VideoEos;

      auto ev = ViewAppEventBuilder(fEosEvent)
        .widget(fVideoWidget)
        .payload(VideoEos(generation))
        .build();
      fUi.sendAppEvent(ev);
    } catch (Exception) {
    }
  }
}

private:

void releaseFfmpegFrame(void* ctx) nothrow {
  yvidtrim_ffmpeg_frame_release(ctx);
}

VideoPixelFormat mapPixelFormat(yvidtrim_ffmpeg_PixFmt fmt) {
  final switch (fmt) {
    case yvidtrim_ffmpeg_PixFmt.rgba8:
      return VideoPixelFormat.rgba8;
    case yvidtrim_ffmpeg_PixFmt.i420:
      return VideoPixelFormat.i420;
    case yvidtrim_ffmpeg_PixFmt.nv12:
      return VideoPixelFormat.nv12;
  }
}

YuvMatrix mapYuvMatrix(yvidtrim_ffmpeg_ColorSpace cs) {
  final switch (cs) {
    case yvidtrim_ffmpeg_ColorSpace.unknown:
    case yvidtrim_ffmpeg_ColorSpace.bt709:
      return YuvMatrix.bt709;
    case yvidtrim_ffmpeg_ColorSpace.bt601:
      return YuvMatrix.bt601;
    case yvidtrim_ffmpeg_ColorSpace.bt2020:
      return YuvMatrix.bt2020;
  }
}

YuvRange mapYuvRange(yvidtrim_ffmpeg_ColorRange cr) {
  final switch (cr) {
    case yvidtrim_ffmpeg_ColorRange.unknown:
    case yvidtrim_ffmpeg_ColorRange.limited:
      return YuvRange.limited;
    case yvidtrim_ffmpeg_ColorRange.full:
      return YuvRange.full;
  }
}

void populateVideoFrame(
  in yvidtrim_ffmpeg_StepResult res,
  ref VideoFrame f
) {
  f.storage = VideoFrameStorage.cpu;
  f.format = mapPixelFormat(res.pix_fmt);
  f.width = res.width;
  f.height = res.height;
  f.matrix = mapYuvMatrix(res.color_space);
  f.range = mapYuvRange(res.color_range);
  f.ptsUs = res.pts_us;
  foreach (i; 0 .. 3) {
    f.planes[i] = VideoPlane(res.planes[i], res.pitches[i]);
  }
  f.release = &releaseFfmpegFrame;
  f.releaseCtx = cast(void*)res.frame_handle;
}

string stringFromChars(const(char)[] buf) {
  foreach (i, c; buf) {
    if (c == '\0') {
      return buf[0 .. i].idup;
    }
  }
  return buf.idup;
}

/**
 * Formats the `info` log line for decode backend `st`. `detail` is the
 * wrapper's reason text; for `vaapi` it is "<codec> via <device>".
 */
string describeHwStatus(
  yvidtrim_ffmpeg_HwStatus st,
  const(char)[] detail
) pure {
  const string d = detail.idup;
  final switch (st) {
    case yvidtrim_ffmpeg_HwStatus.pending:
      return "video decode: pending";
    case yvidtrim_ffmpeg_HwStatus.vaapi:
      return "video decode: VAAPI (" ~ d ~ ")";
    case yvidtrim_ffmpeg_HwStatus.swForced:
      return "video decode: software (forced by --sw-decode)";
    case yvidtrim_ffmpeg_HwStatus.swNoVideo:
      return "video decode: software (no video stream)";
    case yvidtrim_ffmpeg_HwStatus.swCodec:
      return "video decode: software (codec '" ~ d
        ~ "' has no VAAPI support)";
    case yvidtrim_ffmpeg_HwStatus.swDevice:
      return "video decode: software (VAAPI device init failed: " ~ d ~ ")";
    case yvidtrim_ffmpeg_HwStatus.swFormat:
      return "video decode: software (VAAPI rejected " ~ d ~ ")";
    case yvidtrim_ffmpeg_HwStatus.swTransfer:
      return "video decode: software (VAAPI frame download failed: " ~ d
        ~ ")";
  }
}

yvidtrim_ffmpeg_Player* openFfmpegPlayer(in MediaInfo info, bool swDecode) {
  import std.string : toStringz;

  char[512] errBuf = '\0';
  auto player = yvidtrim_ffmpeg_player_open(
    info.path.toStringz(),
    info.primaryVideoIndex,
    info.primaryAudioIndex,
    swDecode ? yvidtrim_ffmpeg_OpenFlags.swDecode : 0,
    errBuf.ptr,
    errBuf.length
  );
  if (player is null) {
    const string msg = stringFromChars(errBuf[]);
    throw new Exception(
      msg.length > 0 ? msg : "Failed to open media player"
    );
  }
  return player;
}

AudioMasterClock createAudioClock(in MediaInfo info, ref bool hasSink) {
  AudioSink sink = null;
  int sampleRate = 48_000;
  int channels = 2;
  const StreamInfo* aud = info.primaryAudio();
  if (aud !is null && aud.sampleRate > 0 && aud.channels > 0) {
    sampleRate = aud.sampleRate;
    channels = aud.channels;
    if (yvidtrim_sdl3_audio_init() == 0) {
      auto stream = yvidtrim_sdl3_audio_open(sampleRate, channels);
      if (stream !is null) {
        sink = new SdlAudioSink(stream);
      }
    }
  }
  hasSink = sink !is null;
  AudioClockParams cp;
  cp.withSink(sink).withSampleRate(sampleRate).withChannels(channels);
  return new AudioMasterClock(cp);
}

version (unittest) {
  import yguilib.video.clock : SystemClock;

  void writeLe32(ubyte[] dst, uint val) {
    dst[0] = cast(ubyte)(val & 0xff);
    dst[1] = cast(ubyte)((val >> 8) & 0xff);
    dst[2] = cast(ubyte)((val >> 16) & 0xff);
    dst[3] = cast(ubyte)((val >> 24) & 0xff);
  }

  void writeLe16(ubyte[] dst, ushort val) {
    dst[0] = cast(ubyte)(val & 0xff);
    dst[1] = cast(ubyte)((val >> 8) & 0xff);
  }

  void removeQuietly(string path) nothrow {
    import std.file : remove;

    try {
      remove(path);
    } catch (Exception) {
    }
  }

  bool waitUntil(scope bool delegate() done) {
    import core.time : MonoTime, seconds;

    const MonoTime deadline = MonoTime.currTime + 5.seconds;
    while (!done() && MonoTime.currTime < deadline) {
      Thread.sleep(1.msecs);
    }
    return done();
  }

  /// Writes a valid silent PCM S16LE WAV file (~200 ms at 48 kHz stereo).
  void writeSilentWav(string path, uint numFrames) {
    import std.file : write;

    const ushort channels = 2;
    const uint sampleRate = 48_000;
    const ushort bitsPerSample = 16;
    const uint dataBytes = numFrames * channels * (bitsPerSample / 8);
    auto buf = new ubyte[44 + dataBytes];
    buf[0 .. 4] = cast(const(ubyte)[])"RIFF";
    writeLe32(buf[4 .. 8], 36 + dataBytes);
    buf[8 .. 12] = cast(const(ubyte)[])"WAVE";
    buf[12 .. 16] = cast(const(ubyte)[])"fmt ";
    writeLe32(buf[16 .. 20], 16);
    writeLe16(buf[20 .. 22], 1);
    writeLe16(buf[22 .. 24], channels);
    writeLe32(buf[24 .. 28], sampleRate);
    writeLe32(buf[28 .. 32], sampleRate * channels * (bitsPerSample / 8));
    writeLe16(buf[32 .. 34], cast(ushort)(channels * (bitsPerSample / 8)));
    writeLe16(buf[34 .. 36], bitsPerSample);
    buf[36 .. 40] = cast(const(ubyte)[])"data";
    writeLe32(buf[40 .. 44], dataBytes);
    write(path, buf);
  }

  final class BackpressureAudioSink : AudioSink {
  public:
    int queued;

    int put(const(ubyte)[] pcmBytes) {
      queued += cast(int)pcmBytes.length;
      return 0;
    }

    void clear() {
      queued = 0;
    }

    void pause() {
    }

    void resume() {
    }

    int getQueuedBytes() {
      return queued;
    }

    void setGain(float g) {
    }

    void close() {
    }
  }
}

unittest {
  // Pixel format, YUV matrix/range mappings, and StepResult -> VideoFrame.
  assert(mapPixelFormat(yvidtrim_ffmpeg_PixFmt.rgba8)
    == VideoPixelFormat.rgba8);
  assert(mapPixelFormat(yvidtrim_ffmpeg_PixFmt.i420) == VideoPixelFormat.i420);
  assert(mapPixelFormat(yvidtrim_ffmpeg_PixFmt.nv12) == VideoPixelFormat.nv12);

  assert(mapYuvMatrix(yvidtrim_ffmpeg_ColorSpace.unknown) == YuvMatrix.bt709);
  assert(mapYuvMatrix(yvidtrim_ffmpeg_ColorSpace.bt601) == YuvMatrix.bt601);
  assert(mapYuvMatrix(yvidtrim_ffmpeg_ColorSpace.bt709) == YuvMatrix.bt709);
  assert(mapYuvMatrix(yvidtrim_ffmpeg_ColorSpace.bt2020) == YuvMatrix.bt2020);

  assert(mapYuvRange(yvidtrim_ffmpeg_ColorRange.unknown) == YuvRange.limited);
  assert(mapYuvRange(yvidtrim_ffmpeg_ColorRange.limited) == YuvRange.limited);
  assert(mapYuvRange(yvidtrim_ffmpeg_ColorRange.full) == YuvRange.full);

  static immutable ubyte[4] dummyPlane = [10, 20, 30, 40];
  yvidtrim_ffmpeg_StepResult res;
  res.kind = yvidtrim_ffmpeg_StepKind.video;
  res.pts_us = 123_456;
  res.width = 640;
  res.height = 360;
  res.pix_fmt = yvidtrim_ffmpeg_PixFmt.nv12;
  res.color_space = yvidtrim_ffmpeg_ColorSpace.bt601;
  res.color_range = yvidtrim_ffmpeg_ColorRange.full;
  res.planes[0] = dummyPlane.ptr;
  res.pitches[0] = 640;
  res.planes[1] = dummyPlane.ptr;
  res.pitches[1] = 640;
  VideoFrame f;
  populateVideoFrame(res, f);
  assert(f.storage == VideoFrameStorage.cpu);
  assert(f.format == VideoPixelFormat.nv12);
  assert(f.width == 640 && f.height == 360);
  assert(f.matrix == YuvMatrix.bt601 && f.range == YuvRange.full);
  assert(f.ptsUs == 123_456);
  assert(f.planes[0].data is dummyPlane.ptr && f.planes[0].pitch == 640);
  assert(f.release is &releaseFfmpegFrame);
  assert(f.releaseCtx is null);
  releaseFfmpegFrame(null);
}

unittest {
  // describeHwStatus formats every decode backend status.
  alias Hw = yvidtrim_ffmpeg_HwStatus;
  assert(describeHwStatus(Hw.pending, "") == "video decode: pending");
  assert(
    describeHwStatus(Hw.vaapi, "h264 via /dev/dri/renderD128")
      == "video decode: VAAPI (h264 via /dev/dri/renderD128)"
  );
  assert(
    describeHwStatus(Hw.swForced, "")
      == "video decode: software (forced by --sw-decode)"
  );
  assert(
    describeHwStatus(Hw.swNoVideo, "")
      == "video decode: software (no video stream)"
  );
  assert(
    describeHwStatus(Hw.swCodec, "mpeg4")
      == "video decode: software (codec 'mpeg4' has no VAAPI support)"
  );
  assert(
    describeHwStatus(Hw.swDevice, "No such device")
      == "video decode: software (VAAPI device init failed: No such device)"
  );
  assert(
    describeHwStatus(Hw.swFormat, "hevc Main 10 1920x1080")
      == "video decode: software (VAAPI rejected hevc Main 10 1920x1080)"
  );
  assert(
    describeHwStatus(Hw.swTransfer, "I/O error")
      == "video decode: software (VAAPI frame download failed: I/O error)"
  );
}

unittest {
  // PlayerSession throws cleanly when media file cannot be opened.
  import yguilib.uisystem : makeHeadlessUiSystem;

  auto ui = makeHeadlessUiSystem();
  MediaInfo badInfo;
  badInfo.path = "/nonexistent/yvidtrim_player_missing.mp4";
  badInfo.primaryVideoIndex = 0;

  PlayerSessionParams params;
  params.withUi(ui).withMediaInfo(badInfo);
  bool threw = false;
  try {
    auto session = new PlayerSession(params);
    session.close();
  } catch (Exception e) {
    threw = e.msg.length > 0;
  }
  assert(threw);
}

unittest {
  // Back-pressure yields DecodeStatus.again when queued audio exceeds 250 ms.
  import std.format : format;
  import std.process : thisProcessID;
  import std.string : toStringz;
  import yvidtrim.media.probe : ProbeResult, probeMediaFile;

  const string wavPath = format("/tmp/yvidtrim_bp_%d.wav", thisProcessID());
  scope (exit) removeQuietly(wavPath);
  writeSilentWav(wavPath, 9_600);
  ProbeResult pr = probeMediaFile(wavPath);
  assert(pr.ok);

  auto sink = new BackpressureAudioSink();
  // 48000 Hz * 2 ch * 4 bytes = 384000 bytes/sec; 200000 bytes > 500 ms.
  sink.queued = 200_000;
  AudioClockParams cp;
  cp.withSink(sink).withSampleRate(48_000).withChannels(2);
  auto clock = new AudioMasterClock(cp);
  scope (exit) clock.close();

  auto raw = yvidtrim_ffmpeg_player_open(
    wavPath.toStringz(), -1, pr.info.primaryAudioIndex, 0, null, 0
  );
  assert(raw !is null);
  auto src = new FfmpegFrameSource(raw, clock);
  scope (exit) src.close();

  assert(!src.getKeyframeOnly());
  src.setKeyframeOnly(true);
  assert(src.getKeyframeOnly());
  assert(src.getAudioEnabled());
  src.setAudioEnabled(false);
  assert(!src.getAudioEnabled());
  src.setAudioEnabled(true);

  VideoFrame f;
  assert(src.next(f) == DecodeStatus.again);

  // Draining below 250 ms allows decoding to proceed to EOF.
  sink.queued = 0;
  DecodeStatus st = DecodeStatus.again;
  foreach (_; 0 .. 200) {
    st = src.next(f);
    if (st == DecodeStatus.endOfStream) {
      break;
    }
    assert(st == DecodeStatus.again);
  }
  assert(st == DecodeStatus.endOfStream);
  src.close();
  src.close();
  assert(!src.isOpen());
  assert(src.next(f) == DecodeStatus.failed);
}

unittest {
  // PlayerSession lifecycle: open WAV, EOS callback, TransportHost ops, close.
  import core.atomic : atomicLoad, atomicOp, atomicStore;
  import std.format : format;
  import std.process : thisProcessID;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.widgets.builder : WidgetBuilder;
  import yguilib.widgets.video_comp : VideoSurface;
  import yvidtrim.media.probe : ProbeResult, probeMediaFile;

  const string wavPath = format("/tmp/yvidtrim_sess_%d.wav", thisProcessID());
  scope (exit) removeQuietly(wavPath);
  writeSilentWav(wavPath, 9_600);
  ProbeResult pr = probeMediaFile(wavPath);
  assert(pr.ok && !pr.info.hasVideo() && pr.info.hasAudio());

  auto ui = makeHeadlessUiSystem();
  shared int eosCalls;
  shared uint eosGen;
  shared bool eosFailed;
  void onEos(uint gen, bool failed) nothrow {
    atomicStore(eosGen, gen);
    atomicStore(eosFailed, failed);
    atomicOp!"+="(eosCalls, 1);
  }

  PlayerSessionParams params;
  params.withUi(ui).withMediaInfo(pr.info).withKeyframes(pr.keyframes)
    .withOnEos(&onEos);
  auto session = new PlayerSession(params);
  scope (exit) session.close();

  auto surfaceWidget = WidgetBuilder.make(ui).name("vid").build();
  surfaceWidget.components.videoSurface = new VideoSurface(session.getStream());
  session.setVideoWidget(surfaceWidget);

  assert(waitUntil(() => atomicLoad(eosCalls) >= 1));
  assert(!atomicLoad(eosFailed));
  assert(atomicLoad(eosGen) == session.getPendingGeneration());

  const uint prevGen = session.getPendingGeneration();
  session.seek(50_000, true);
  assert(session.getPendingGeneration() == prevGen + 1);
  assert(session.getSource().getKeyframeOnly());
  assert(session.getClockNowUs() == 50_000);
  assert(waitUntil(() => atomicLoad(eosCalls) >= 2));

  session.play();
  assert(!session.getClock().getPaused());
  session.setPlaybackRate(2.0f);
  assert(session.getClock().getRate() == 2.0f);
  session.setAudioEnabled(false);
  assert(!session.getSource().getAudioEnabled());
  assert(!session.isMuted());
  session.setMuted(true);
  assert(session.isMuted());
  assert(session.getClock().isMuted());
  session.setMuted(false);
  assert(!session.isMuted());
  assert(!session.getClock().isMuted());
  session.pause();
  assert(session.getClock().getPaused());

  session.close();
  session.setMuted(true);
  assert(!session.isMuted());
  session.close();
  assert(session.isClosed());
  assert(!session.getProducer().getRunning());
  assert(session.getQueue().isClosed());

  // Default onEos (null) posts eosEvent via UiSystem.sendAppEvent.
  const eosEv = ui.getEvents().register("test.player.eos");
  PlayerSessionParams defaultParams;
  defaultParams.withUi(ui).withMediaInfo(pr.info).withKeyframes(pr.keyframes)
    .withEosEvent(eosEv);
  auto defaultSess = new PlayerSession(defaultParams);
  scope (exit) defaultSess.close();
  Thread.sleep(40.msecs);
  defaultSess.close();
  assert(defaultSess.isClosed());
}

version (unittest) {
  bool createTestAvMp4(string path) {
    import std.process : execute;

    try {
      const auto res = execute([
        "ffmpeg", "-y", "-loglevel", "error",
        "-f", "lavfi", "-i", "testsrc2=size=64x64:rate=25:duration=6",
        "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000:duration=6",
        "-c:v", "libx264", "-preset", "fast", "-g", "50",
        "-c:a", "aac", "-b:a", "64k",
        path,
      ]);
      return res.status == 0;
    } catch (Exception) {
      return false;
    }
  }

  VideoFrame decodeNextVideoFrame(FfmpegFrameSource src) {
    import yguilib.video.frame : releaseFrame;

    VideoFrame f;
    foreach (_; 0 .. 1_000) {
      const DecodeStatus st = src.next(f);
      if (st == DecodeStatus.frame) {
        return f;
      }
      assert(st == DecodeStatus.again, "unexpected decode failure or EOF");
    }
    releaseFrame(f);
    assert(false, "timed out waiting for video frame");
  }
}

unittest {
  // Paused video+audio startup, keyframe scrub, and paused rewind never
  // deadlock on the 250 ms audio-only back-pressure threshold.
  import std.format : format;
  import std.process : thisProcessID;
  import std.string : toStringz;
  import yguilib.video.frame : releaseFrame;
  import yvidtrim.media.probe : ProbeResult, probeMediaFile;

  const string mp4Path = format("/tmp/yvidtrim_av_%d.mp4", thisProcessID());
  scope (exit) removeQuietly(mp4Path);
  if (!createTestAvMp4(mp4Path)) {
    return;
  }
  ProbeResult pr = probeMediaFile(mp4Path);
  assert(pr.ok && pr.info.hasVideo() && pr.info.hasAudio());

  auto sink = new BackpressureAudioSink();
  AudioClockParams cp;
  cp.withSink(sink).withSampleRate(48_000).withChannels(1);
  auto clock = new AudioMasterClock(cp);
  scope (exit) clock.close();

  auto raw = yvidtrim_ffmpeg_player_open(
    mp4Path.toStringz(),
    pr.info.primaryVideoIndex,
    pr.info.primaryAudioIndex,
    yvidtrim_ffmpeg_OpenFlags.swDecode,
    null,
    0
  );
  assert(raw !is null);
  auto src = new FfmpegFrameSource(raw, clock);
  scope (exit) src.close();

  // 1. Paused startup at 0 produces frame 0 even when audio exceeds 250 ms.
  clock.seekTo(0);
  src.setKeyframeOnly(false);
  src.seek(0);
  // Seed > 500 ms queued audio (48 kHz * 1 ch * 4 B = 192 KB/s) so this
  // regression check triggers regardless of host CPU thread count.
  sink.queued = 100_000;
  assert(clock.getQueuedUs() > audioLeadBackpressureUs);
  VideoFrame f0 = decodeNextVideoFrame(src);
  assert(f0.ptsUs == 0);
  releaseFrame(f0);

  // 2. Keyframe-only scrollbar drag skips audio and produces keyframe.
  clock.seekTo(4_000_000);
  src.setKeyframeOnly(true);
  src.seek(4_000_000);
  VideoFrame fDrag = decodeNextVideoFrame(src);
  assert(fDrag.ptsUs >= 3_800_000 && fDrag.ptsUs <= 4_200_000);
  assert(sink.queued == 0);
  releaseFrame(fDrag);

  // 3. Paused rewind (precise seek backward) produces target frame even when
  //    audio queue exceeds the 250 ms audio-only threshold.
  clock.seekTo(1_200_000);
  src.setKeyframeOnly(false);
  src.seek(1_200_000);
  sink.queued = 100_000;
  VideoFrame fRewind = decodeNextVideoFrame(src);
  assert(fRewind.ptsUs >= 1_100_000 && fRewind.ptsUs <= 1_300_000);
  releaseFrame(fRewind);

  // 4. Safety cap still throttles video+audio when audio runs far ahead.
  sink.queued = 1_000_000; // > 5 s at 192 KB/s.
  VideoFrame throttled;
  assert(src.next(throttled) == DecodeStatus.again);
}

unittest {
  // PlayerSession delivers initial, dragged, and rewound frames while paused.
  import std.format : format;
  import std.process : thisProcessID;
  import yguilib.uisystem : makeHeadlessUiSystem;
  import yguilib.video.frame : releaseFrame;
  import yvidtrim.media.probe : ProbeResult, probeMediaFile;

  const string mp4Path = format("/tmp/yvidtrim_av_s_%d.mp4", thisProcessID());
  scope (exit) removeQuietly(mp4Path);
  if (!createTestAvMp4(mp4Path)) {
    return;
  }
  ProbeResult pr = probeMediaFile(mp4Path);
  assert(pr.ok && pr.info.hasVideo() && pr.info.hasAudio());

  auto ui = makeHeadlessUiSystem();
  PlayerSessionParams params;
  params.withUi(ui)
    .withMediaInfo(pr.info)
    .withKeyframes(pr.keyframes)
    .withSwDecode(true);
  auto session = new PlayerSession(params);
  scope (exit) session.close();

  // Initial paused frame arrives without needing play().
  assert(waitUntil(() => session.getQueue().length() > 0));
  auto first = session.getQueue().popFirst();
  assert(!first.isNull);
  VideoFrame f0 = first.get;
  assert(f0.ptsUs == 0);
  releaseFrame(f0);

  // Scrub forward with keyframe-only drag just after start.
  session.seek(4_000_000, true);
  assert(waitUntil(() => session.getQueue().length() > 0));
  auto dragged = session.getQueue().popFirst();
  assert(!dragged.isNull);
  VideoFrame fd = dragged.get;
  assert(fd.generation == session.getPendingGeneration());
  assert(fd.ptsUs >= 3_800_000 && fd.ptsUs <= 4_200_000);
  releaseFrame(fd);

  // End drag / rewind while still paused (precise seek).
  session.seek(1_200_000, false);
  assert(waitUntil(() => session.getQueue().length() > 0));
  auto rewound = session.getQueue().popFirst();
  assert(!rewound.isNull);
  VideoFrame fr = rewound.get;
  assert(fr.generation == session.getPendingGeneration());
  assert(fr.ptsUs >= 1_100_000 && fr.ptsUs <= 1_300_000);
  releaseFrame(fr);
}
