/**
 * Audio-master playback clock backed by an AudioSink with silent fallback.
 */
module yvidtrim.media.audio_clock;

import core.sync.mutex : Mutex;
import yguilib.video.clock : PlaybackClock, SystemClock;
import yvidtrim.clibs.sdl3;

/// Abstract audio output sink used by `AudioMasterClock`.
interface AudioSink {
  /// Queues interleaved F32 PCM bytes; returns 0 on success or -1 on error.
  int put(const(ubyte)[] pcmBytes);

  /// Discards all currently queued audio bytes.
  void clear();

  /// Pauses playback on the audio sink.
  void pause();

  /// Resumes playback on the audio sink.
  void resume();

  /// Returns the number of bytes currently queued (>= 0).
  int getQueuedBytes();

  /// Sets the audio output gain multiplier (>= 0.0f finite).
  void setGain(float g);

  /// Closes and releases the audio sink (idempotent).
  void close();
}

/// `AudioSink` backed by an SDL3 playback audio stream.
final class SdlAudioSink : AudioSink {
  @disable this();

  /// Creates a sink owning `stream` (must not be null).
  this(yvidtrim_sdl3_AudioStream* stream) {
    assert(stream !is null, "audio stream must not be null");
    fStream = stream;
  }

  /// Queues interleaved F32 PCM bytes; returns 0 on success or -1 on error.
  int put(const(ubyte)[] pcmBytes) {
    if (fStream is null) {
      return -1;
    }
    if (pcmBytes.length == 0) {
      return 0;
    }
    return yvidtrim_sdl3_audio_put(
      fStream, pcmBytes.ptr, cast(int)pcmBytes.length
    );
  }

  /// Discards all currently queued audio bytes.
  void clear() {
    yvidtrim_sdl3_audio_clear(fStream);
  }

  /// Pauses playback on the audio stream's device.
  void pause() {
    yvidtrim_sdl3_audio_pause(fStream);
  }

  /// Resumes playback on the audio stream's device.
  void resume() {
    yvidtrim_sdl3_audio_resume(fStream);
  }

  /// Returns the number of bytes currently queued (>= 0).
  int getQueuedBytes() {
    return yvidtrim_sdl3_audio_queued_bytes(fStream);
  }

  /// Sets the audio output gain multiplier (>= 0.0f finite).
  void setGain(float g) {
    yvidtrim_sdl3_audio_set_gain(fStream, g);
  }

  /// Closes the SDL3 audio stream (idempotent).
  void close() {
    if (fStream !is null) {
      yvidtrim_sdl3_audio_close(fStream);
      fStream = null;
    }
  }

private:
  yvidtrim_sdl3_AudioStream* fStream;
}

/// Fluent configuration parameters for `AudioMasterClock`.
struct AudioClockParams {
  /// Audio sink (@nullable for silent fallback / video-only / headless).
  AudioSink sink;
  /// Audio sample rate in Hz (must be > 0 when `sink` is non-null).
  int sampleRate = 48_000;
  /// Audio channel count (must be > 0 when `sink` is non-null).
  int channels = 2;
  /// Fallback clock (@nullable; defaults to a new `SystemClock`).
  SystemClock fallbackClock;

  /// Sets the audio sink (may be null).
  ref AudioClockParams withSink(AudioSink s) return {
    sink = s;
    return this;
  }

  /// Sets the sample rate in Hz.
  ref AudioClockParams withSampleRate(int rate) return {
    sampleRate = rate;
    return this;
  }

  /// Sets the channel count.
  ref AudioClockParams withChannels(int ch) return {
    channels = ch;
    return this;
  }

  /// Sets the fallback `SystemClock` (may be null).
  ref AudioClockParams withFallbackClock(SystemClock clock) return {
    fallbackClock = clock;
    return this;
  }
}

/**
 * Thread-safe `PlaybackClock` driven by audio device drain position at 1x,
 * with seamless `SystemClock` fallback when silent, rate != 1x, seeking, or
 * after audio EOF drains to zero.
 */
final class AudioMasterClock : PlaybackClock {
  @disable this();

  /// Constructs a paused clock at 0 from fluent `params`.
  this(ref AudioClockParams params) {
    if (params.sink !is null) {
      assert(params.sampleRate > 0, "sampleRate must be positive");
      assert(params.channels > 0, "channels must be positive");
    }
    fMutex = new Mutex();
    fSink = params.sink;
    fFallback = params.fallbackClock !is null
      ? params.fallbackClock
      : new SystemClock();
    fBytesPerSec = params.sink !is null
      ? cast(long)params.sampleRate * params.channels * cast(long)float.sizeof
      : 0;
    fFallback.pause();
    fFallback.seekTo(0);
    fFallback.setRate(1.0f);
  }

  invariant {
    assert(fMutex !is null);
    assert(fFallback !is null);
    assert(fRate > 0.0f);
  }

  /// Current media time in microseconds.
  long getNowUs() {
    synchronized (fMutex) {
      return nowUsLocked();
    }
  }

  /// True while media time is frozen.
  bool getPaused() {
    synchronized (fMutex) {
      return fPaused;
    }
  }

  /// Current playback rate (> 0; 1.0f is real time).
  float getRate() {
    synchronized (fMutex) {
      return fRate;
    }
  }

  /// Freezes media time and pauses the audio sink. No-op when paused.
  void pause() {
    synchronized (fMutex) {
      if (fPaused) {
        return;
      }
      fPausedAtUs = nowUsLocked();
      fPaused = true;
      fFallback.pause();
      fFallback.seekTo(fPausedAtUs);
      if (fSink !is null && !fClosed) {
        fSink.pause();
      }
    }
  }

  /// Lets media time advance and resumes audio when rate is 1x.
  void resume() {
    synchronized (fMutex) {
      if (!fPaused) {
        return;
      }
      fPaused = false;
      fFallback.seekTo(fPausedAtUs);
      fFallback.resume();
      if (fSink !is null && !fClosed && fRate == 1.0f
          && !fHandedOffToFallback) {
        fSink.resume();
      }
    }
  }

  /// Jumps to `us`, clears queued audio, and preserves paused/running state.
  void seekTo(long us) {
    synchronized (fMutex) {
      if (fSink !is null && !fClosed) {
        fSink.clear();
      }
      ++fGeneration;
      fHasAudioAnchor = false;
      fAudioEof = false;
      fHandedOffToFallback = false;
      fSubmittedEndPtsUs = us;
      fLastReportedUs = us;
      fPausedAtUs = us;
      fFallback.seekTo(us);
    }
  }

  /// Current seek generation, incremented on every `seekTo()`.
  uint getGeneration() {
    synchronized (fMutex) {
      return fGeneration;
    }
  }

  /// Sets playback rate `r` (> 0); mutes and clears sink when `r != 1.0f`.
  void setRate(float r) {
    assert(r > 0.0f, "rate must be positive");
    synchronized (fMutex) {
      if (r == fRate) {
        return;
      }
      const long cur = nowUsLocked();
      fRate = r;
      fPausedAtUs = cur;
      fLastReportedUs = cur;
      fFallback.seekTo(cur);
      fFallback.setRate(r);
      fHasAudioAnchor = false;
      fHandedOffToFallback = false;
      if (fSink !is null && !fClosed) {
        if (r != 1.0f) {
          fSink.pause();
          fSink.clear();
        } else {
          fSink.clear();
          if (!fPaused) {
            fSink.resume();
          }
        }
      }
    }
  }

  /// Queues decoded F32 PCM bytes starting at `ptsUs` when active at 1x.
  void pushPcm(long ptsUs, const(ubyte)[] pcmBytes) {
    synchronized (fMutex) {
      pushPcmLocked(ptsUs, pcmBytes);
    }
  }

  /**
   * Queues decoded F32 PCM bytes starting at `ptsUs` when active at 1x and
   * `expectedGeneration` matches `getGeneration()`. Stale chunks are dropped.
   */
  void pushPcmForGeneration(
    long ptsUs,
    const(ubyte)[] pcmBytes,
    uint expectedGeneration
  ) {
    synchronized (fMutex) {
      if (expectedGeneration != fGeneration) {
        return;
      }
      pushPcmLocked(ptsUs, pcmBytes);
    }
  }

  /**
   * Clears queued audio and resets the audio anchor when `expectedGeneration`
   * matches `getGeneration()`, dropping any stray PCM
   * queued before a worker seek.
   */
  void clearBufferedForGeneration(uint expectedGeneration) {
    synchronized (fMutex) {
      if (expectedGeneration != fGeneration) {
        return;
      }
      if (fSink !is null && !fClosed) {
        fSink.clear();
      }
      fHasAudioAnchor = false;
      fAudioEof = false;
      fHandedOffToFallback = false;
    }
  }

  /// Marks that no more audio PCM packets will arrive before a seek.
  void notifyAudioEof() {
    synchronized (fMutex) {
      fAudioEof = true;
    }
  }

  /// Marks audio EOF only when `expectedGeneration` matches `getGeneration()`.
  void notifyAudioEofForGeneration(uint expectedGeneration) {
    synchronized (fMutex) {
      if (expectedGeneration == fGeneration) {
        fAudioEof = true;
      }
    }
  }

  /// True while audio output is muted.
  bool isMuted() {
    synchronized (fMutex) {
      return fMuted;
    }
  }

  /// Mutes or unmutes audio output while keeping the stream draining.
  void setMuted(bool enabled) {
    synchronized (fMutex) {
      fMuted = enabled;
      if (fSink !is null && !fClosed) {
        fSink.setGain(enabled ? 0.0f : 1.0f);
      }
    }
  }

  /// Duration in microseconds of audio currently queued in the sink.
  long getQueuedUs() {
    synchronized (fMutex) {
      if (fSink is null || fClosed || fBytesPerSec <= 0) {
        return 0;
      }
      return bytesToUs(fSink.getQueuedBytes());
    }
  }

  /// Closes the underlying audio sink and stops playback. Idempotent.
  void close() {
    synchronized (fMutex) {
      if (fClosed) {
        return;
      }
      fPausedAtUs = nowUsLocked();
      fClosed = true;
      fHasAudioAnchor = false;
      fFallback.pause();
      fFallback.seekTo(fPausedAtUs);
      if (fSink !is null) {
        fSink.pause();
        fSink.clear();
        fSink.close();
        fSink = null;
      }
    }
  }

private:
  Mutex fMutex;
  AudioSink fSink;
  SystemClock fFallback;
  const long fBytesPerSec;
  bool fPaused = true;
  float fRate = 1.0f;
  long fPausedAtUs = 0;
  long fSubmittedEndPtsUs = 0;
  long fLastReportedUs = 0;
  bool fHasAudioAnchor = false;
  bool fAudioEof = false;
  bool fHandedOffToFallback = false;
  bool fClosed = false;
  bool fMuted = false;
  uint fGeneration = 0;

  void pushPcmLocked(long ptsUs, const(ubyte)[] pcmBytes) {
    if (fSink is null || fClosed || fRate != 1.0f || pcmBytes.length == 0) {
      return;
    }
    if (fSink.put(pcmBytes) == 0) {
      const long chunkUs = bytesToUs(cast(long)pcmBytes.length);
      fSubmittedEndPtsUs = ptsUs + chunkUs;
      fHasAudioAnchor = true;
      fAudioEof = false;
      fHandedOffToFallback = false;
    }
  }

  long bytesToUs(long byteCount) const {
    if (fBytesPerSec <= 0 || byteCount <= 0) {
      return 0;
    }
    return (byteCount * 1_000_000L) / fBytesPerSec;
  }

  long nowUsLocked() {
    if (fPaused) {
      return fPausedAtUs;
    }
    if (fSink is null || fClosed || fRate != 1.0f || !fHasAudioAnchor) {
      return fFallback.getNowUs();
    }
    if (fHandedOffToFallback) {
      const long fbUs = fFallback.getNowUs();
      if (fbUs > fLastReportedUs) {
        fLastReportedUs = fbUs;
      }
      return fLastReportedUs;
    }
    const int qb = fSink.getQueuedBytes();
    if (fAudioEof && qb <= 0) {
      const long handoffUs = fSubmittedEndPtsUs > fLastReportedUs
        ? fSubmittedEndPtsUs
        : fLastReportedUs;
      fHandedOffToFallback = true;
      fLastReportedUs = handoffUs;
      fFallback.seekTo(handoffUs);
      fFallback.resume();
      return handoffUs;
    }
    long pts = fSubmittedEndPtsUs - bytesToUs(qb);
    if (pts < fLastReportedUs) {
      pts = fLastReportedUs;
    } else {
      fLastReportedUs = pts;
    }
    return pts;
  }
}

version (unittest) {
  private final class FakeAudioSink : AudioSink {
  public:
    int putCalls;
    int clearCalls;
    int pauseCalls;
    int resumeCalls;
    int gainCalls;
    int closeCalls;
    int queued;
    float currentGain = 1.0f;
    bool isPaused = true;
    bool closed;
    int putResult = 0;

    int put(const(ubyte)[] pcmBytes) {
      putCalls++;
      if (putResult != 0) {
        return putResult;
      }
      queued += cast(int)pcmBytes.length;
      return 0;
    }

    void clear() {
      clearCalls++;
      queued = 0;
    }

    void pause() {
      pauseCalls++;
      isPaused = true;
    }

    void resume() {
      resumeCalls++;
      isPaused = false;
    }

    int getQueuedBytes() {
      return queued;
    }

    void setGain(float g) {
      gainCalls++;
      currentGain = g;
    }

    void close() {
      closeCalls++;
      closed = true;
    }
  }
}

unittest {
  // Silent fallback when sink is null.
  long fakeTime = 1_000;
  auto fb = new SystemClock();
  fb.nowUsSource(() => fakeTime);
  AudioClockParams params;
  params.withFallbackClock(fb);
  auto clock = new AudioMasterClock(params);
  scope (exit) clock.close();

  assert(clock.getPaused());
  assert(clock.getRate() == 1.0f);
  assert(clock.getNowUs() == 0);
  assert(clock.getQueuedUs() == 0);
  fakeTime += 50_000;
  assert(clock.getNowUs() == 0);

  clock.resume();
  assert(!clock.getPaused());
  fakeTime += 25_000;
  assert(clock.getNowUs() == 25_000);

  clock.setRate(2.0f);
  assert(clock.getRate() == 2.0f);
  fakeTime += 10_000;
  assert(clock.getNowUs() == 45_000);

  clock.pause();
  assert(clock.getPaused());
  fakeTime += 100_000;
  assert(clock.getNowUs() == 45_000);

  clock.seekTo(500_000);
  assert(clock.getPaused());
  assert(clock.getNowUs() == 500_000);
  clock.resume();
  fakeTime += 10_000;
  assert(clock.getNowUs() == 520_000);
}

unittest {
  // Audio-active playback, queuedUs calculation, and monotonic clamping.
  // 1000 Hz, 1 ch, F32 -> 4000 bytes/sec (4 bytes/ms = 1 byte per 250 us).
  long fakeTime = 0;
  auto fb = new SystemClock();
  fb.nowUsSource(() => fakeTime);
  auto sink = new FakeAudioSink();
  AudioClockParams params;
  params.withSink(sink).withSampleRate(1_000).withChannels(1)
    .withFallbackClock(fb);
  auto clock = new AudioMasterClock(params);
  scope (exit) clock.close();

  ubyte[400] chunk; // 100 ms at 4000 bytes/sec.
  clock.resume();
  assert(!sink.isPaused);
  // Before first audio anchor, fallback clock drives nowUs.
  fakeTime += 15_000;
  assert(clock.getNowUs() == 15_000);

  // Push 100 ms starting at 100_000 us -> submittedEndPtsUs = 200_000.
  clock.pushPcm(100_000, chunk[]);
  assert(sink.queued == 400);
  assert(clock.getQueuedUs() == 100_000);
  assert(clock.getNowUs() == 100_000);

  // Drain 40 ms -> 240 bytes remaining (60 ms queued) -> nowUs = 140_000.
  sink.queued = 240;
  assert(clock.getQueuedUs() == 60_000);
  assert(clock.getNowUs() == 140_000);

  // Backward jitter in queuedBytes is clamped monotonically.
  sink.queued = 320;
  assert(clock.getNowUs() == 140_000);

  // seekTo clears sink, resets monotonic clamp and audio anchor.
  clock.seekTo(50_000);
  assert(sink.clearCalls == 1);
  assert(sink.queued == 0);
  assert(clock.getNowUs() == 50_000);
  fakeTime += 10_000;
  assert(clock.getNowUs() == 60_000);
}

unittest {
  // Rate transitions, pause/resume, audio-EOF handoff, and idempotent close.
  long fakeTime = 1_000;
  auto fb = new SystemClock();
  fb.nowUsSource(() => fakeTime);
  auto sink = new FakeAudioSink();
  AudioClockParams params;
  params.withSink(sink).withSampleRate(1_000).withChannels(1)
    .withFallbackClock(fb);
  auto clock = new AudioMasterClock(params);

  ubyte[400] chunk; // 100 ms.
  clock.resume();
  clock.pushPcm(0, chunk[]);
  sink.queued = 200; // 50 ms remaining -> nowUs = 50_000.
  assert(clock.getNowUs() == 50_000);

  // Switching off 1x pauses & clears sink and drops pushPcm calls.
  clock.setRate(2.0f);
  assert(sink.isPaused);
  assert(sink.queued == 0);
  clock.pushPcm(200_000, chunk[]);
  assert(sink.queued == 0);
  fakeTime += 20_000;
  assert(clock.getNowUs() == 90_000);

  // Switching back to 1x resumes sink and uses fallback until audio anchor.
  clock.setRate(1.0f);
  assert(!sink.isPaused);
  fakeTime += 10_000;
  assert(clock.getNowUs() == 100_000);

  // Audio-EOF handoff: drains queued audio first, then hands off to fallback.
  clock.seekTo(1_000_000);
  clock.pushPcm(1_000_000, chunk[]); // end = 1_100_000.
  sink.queued = 100; // 25 ms queued -> 1_075_000.
  clock.notifyAudioEof();
  assert(clock.getNowUs() == 1_075_000);

  // Drain to 0: hands off to fallback rebased at 1_100_000.
  sink.queued = 0;
  assert(clock.getNowUs() == 1_100_000);
  fakeTime += 40_000;
  assert(clock.getNowUs() == 1_140_000);

  // Pause freezes at current handoff position, close is idempotent.
  clock.pause();
  assert(sink.isPaused);
  fakeTime += 50_000;
  assert(clock.getNowUs() == 1_140_000);
  clock.close();
  clock.close();
  assert(sink.closed);
  assert(sink.closeCalls == 1);
}

unittest {
  // Mute/unmute sets sink gain while keeping audio stream draining and clock
  // continuous; silent fallback tracks isMuted without a sink.
  long fakeTime = 0;
  auto fb = new SystemClock();
  fb.nowUsSource(() => fakeTime);
  auto sink = new FakeAudioSink();
  AudioClockParams params;
  params.withSink(sink).withSampleRate(1_000).withChannels(1)
    .withFallbackClock(fb);
  auto clock = new AudioMasterClock(params);

  ubyte[400] chunk; // 100 ms at 4000 bytes/sec.
  clock.resume();
  clock.pushPcm(0, chunk[]);
  sink.queued = 300; // 75 ms queued -> 25_000 us.
  assert(!clock.isMuted());
  assert(clock.getNowUs() == 25_000);

  clock.setMuted(true);
  assert(clock.isMuted());
  assert(sink.gainCalls == 1);
  assert(sink.currentGain == 0.0f);
  assert(!sink.isPaused);
  assert(sink.clearCalls == 0);
  sink.queued = 200; // Draining continues smoothly while muted.
  assert(clock.getNowUs() == 50_000);

  clock.setMuted(false);
  assert(!clock.isMuted());
  assert(sink.gainCalls == 2);
  assert(sink.currentGain == 1.0f);
  sink.queued = 100;
  assert(clock.getNowUs() == 75_000);

  clock.close();
  // Calling muted after close updates state without touching closed sink.
  clock.setMuted(true);
  assert(clock.isMuted());
  assert(sink.gainCalls == 2);

  // Silent fallback (null sink).
  AudioClockParams silentParams;
  silentParams.withFallbackClock(fb);
  auto silentClock = new AudioMasterClock(silentParams);
  scope (exit) silentClock.close();
  assert(!silentClock.isMuted());
  silentClock.setMuted(true);
  assert(silentClock.isMuted());
  silentClock.setMuted(false);
  assert(!silentClock.isMuted());
}

unittest {
  // Generation gating drops stale PCM, clear, and EOF after seekTo().
  long fakeTime = 0;
  auto fb = new SystemClock();
  fb.nowUsSource(() => fakeTime);
  auto sink = new FakeAudioSink();
  AudioClockParams params;
  params.withSink(sink).withSampleRate(1_000).withChannels(1)
    .withFallbackClock(fb);
  auto clock = new AudioMasterClock(params);
  scope (exit) clock.close();

  ubyte[400] chunk; // 100 ms.
  assert(clock.getGeneration() == 0);
  clock.resume();
  clock.pushPcmForGeneration(0, chunk[], 0);
  assert(sink.queued == 400);

  clock.seekTo(500_000);
  const uint gen1 = clock.getGeneration();
  assert(gen1 == 1);
  assert(sink.queued == 0);

  // Stale generation 0 writes and EOF are ignored.
  clock.pushPcmForGeneration(9_000_000, chunk[], 0);
  assert(sink.queued == 0);
  clock.notifyAudioEofForGeneration(0);
  assert(clock.getNowUs() == 500_000);

  // Matching generation writes succeed; stale clear does not wipe them.
  clock.pushPcmForGeneration(500_000, chunk[], gen1);
  assert(sink.queued == 400);
  clock.clearBufferedForGeneration(0);
  assert(sink.queued == 400);

  // Matching generation clear empties queued audio without bumping generation.
  clock.clearBufferedForGeneration(gen1);
  assert(sink.queued == 0);
  assert(clock.getGeneration() == gen1);

  // Matching generation EOF triggers handoff once drained.
  clock.pushPcmForGeneration(500_000, chunk[], gen1);
  clock.notifyAudioEofForGeneration(gen1);
  sink.queued = 0;
  assert(clock.getNowUs() == 600_000);
}
