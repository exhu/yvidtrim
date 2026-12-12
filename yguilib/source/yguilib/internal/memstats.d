/**
 * Optional resource telemetry (peak texture, renderbuffer and heap usage)
 * compiled in only with `version (MemTelemetry)`, enabled in DUB `debug` and
 * `unittest` build types. Without the version every telemetry entry point is
 * an empty stub.
 *
 * Texture and renderbuffer tracking is main-thread only, like all GL
 * access.
 */
module yguilib.internal.memstats;

package(yguilib):

version (MemTelemetry) {
  /**
   * Tracks live GL images (textures or renderbuffers) by id: peak
   * count/memory and the largest/smallest images by bytes. Each image is
   * `w` x `h` pixels of `bytesPerPixel` bytes (for multisampled storage,
   * format bytes times samples).
   */
  struct GpuImageStats {
    struct Dim {
      int w;
      int h;
    }

    struct Entry {
      Dim dim;
      ulong bytes;
    }

    Entry[uint] live;
    ulong curBytes;
    ulong peakBytes;
    size_t peakCount;
    Dim maxDim;
    ulong maxBytes;
    Dim minDim;
    ulong minBytes;

    /// Records creation of image `id` or re-specification of its storage.
    void onAlloc(uint id, int w, int h, int bytesPerPixel) {
      assert(w >= 0 && h >= 0, "image dimensions must be >= 0");
      assert(bytesPerPixel > 0, "bytes per pixel must be > 0");
      if (auto p = id in live) {
        curBytes -= p.bytes;
      }
      const b = bytesOf(Dim(w, h), bytesPerPixel);
      live[id] = Entry(Dim(w, h), b);
      curBytes += b;
      if (curBytes > peakBytes) {
        peakBytes = curBytes;
      }
      if (live.length > peakCount) {
        peakCount = live.length;
      }
      if (b > maxBytes) {
        maxBytes = b;
        maxDim = Dim(w, h);
      }
      if (b > 0 && (minBytes == 0 || b < minBytes)) {
        minBytes = b;
        minDim = Dim(w, h);
      }
    }

    /// Records deletion of image `id`.
    void onFree(uint id) {
      if (auto p = id in live) {
        curBytes -= p.bytes;
        live.remove(id);
      }
    }

    static ulong bytesOf(Dim d, int bytesPerPixel) {
      if (d.w <= 0 || d.h <= 0) {
        return 0;
      }
      return cast(ulong) d.w * d.h * bytesPerPixel;
    }
  }

  /// Peaks of D GC heap and C (malloc) heap usage.
  struct HeapStats {
    ulong maxGcUsed;
    ulong maxGcTotal;
    ulong maxCUsed;
    long lastSampleNs = 0;
    bool hasSampled = false;

    void sample() {
      import core.memory : GC;
      import core.time : MonoTime, ticksToNSecs;
      const s = GC.stats();
      if (s.usedSize > maxGcUsed) {
        maxGcUsed = s.usedSize;
      }
      if (s.usedSize + s.freeSize > maxGcTotal) {
        maxGcTotal = s.usedSize + s.freeSize;
      }
      const c = getCHeapUsed();
      if (c > maxCUsed) {
        maxCUsed = c;
      }
      lastSampleNs = ticksToNSecs(MonoTime.currTime.ticks);
      hasSampled = true;
    }

    void sampleThrottled(long minIntervalNs) {
      import core.time : MonoTime, ticksToNSecs;
      const long nowNs = ticksToNSecs(MonoTime.currTime.ticks);
      if (hasSampled && (nowNs - lastSampleNs) < minIntervalNs) {
        return;
      }
      sample();
    }
  }

  /// Records texture `id` as `w` x `h` texels of `bytesPerTexel` bytes.
  void telemetryTextureAlloc(uint id, int w, int h, int bytesPerTexel) {
    gTextures.onAlloc(id, w, h, bytesPerTexel);
  }

  void telemetryTextureFree(uint id) {
    gTextures.onFree(id);
  }

  /**
   * Records renderbuffer `id` as `w` x `h` pixels of `bytesPerPixel`
   * bytes (format bytes times samples when multisampled).
   */
  void telemetryRenderbufferAlloc(
    uint id,
    int w,
    int h,
    int bytesPerPixel
  ) {
    gRenderbuffers.onAlloc(id, w, h, bytesPerPixel);
  }

  void telemetryRenderbufferFree(uint id) {
    gRenderbuffers.onFree(id);
  }

  void telemetrySampleHeap() {
    enum long heapSampleIntervalNs = 250_000_000L;
    gHeap.sampleThrottled(heapSampleIntervalNs);
  }

  /// Logs the peaks collected so far at info level.
  void logMemStats() {
    import std.logger : infof;
    gHeap.sample();
    logImageStats("Texture stats (all formats, incl. video planes)",
      gTextures);
    logImageStats("Renderbuffer stats (incl. MSAA samples)",
      gRenderbuffers);
    infof(
      "Heap stats: max GC used=%s, max GC total=%s, max non-GC=%s",
      formatBytes(gHeap.maxGcUsed), formatBytes(gHeap.maxGcTotal),
      formatBytes(gHeap.maxCUsed)
    );
  }

private:
  void logImageStats(string title, const ref GpuImageStats s) {
    import std.logger : infof;
    infof(
      "%s: max memory=%s, max count=%s, largest=%dx%d (%s), "
      ~ "smallest=%dx%d (%s)",
      title, formatBytes(s.peakBytes), s.peakCount,
      s.maxDim.w, s.maxDim.h, formatBytes(s.maxBytes),
      s.minDim.w, s.minDim.h, formatBytes(s.minBytes)
    );
  }

  version (CRuntime_Glibc) {
    extern (C) {
      struct MallInfo2 {
        size_t arena, ordblks, smblks, hblks, hblkhd, usmblks, fsmblks;
        size_t uordblks, fordblks, keepcost;
      }
      MallInfo2 mallinfo2() nothrow @nogc;
    }

    ulong getCHeapUsed() {
      const m = mallinfo2();
      return m.uordblks + m.hblkhd;
    }
  } else {
    ulong getCHeapUsed() {
      return 0;
    }
  }

  __gshared GpuImageStats gTextures;
  __gshared GpuImageStats gRenderbuffers;
  __gshared HeapStats gHeap;

package(yguilib):

  unittest {
    GpuImageStats t;
    assert(t.minDim == GpuImageStats.Dim(0, 0));
    assert(t.minBytes == 0);
    t.onAlloc(1, 10, 10, 4);
    assert(t.minDim == GpuImageStats.Dim(10, 10));
    assert(t.minBytes == 400);
    t.onAlloc(2, 20, 5, 4);
    assert(t.curBytes == 800);
    assert(t.peakCount == 2);
    assert(t.minDim == GpuImageStats.Dim(10, 10));
    assert(t.minBytes == 400);
    t.onAlloc(1, 30, 10, 4); // resize replaces the old size
    assert(t.curBytes == 400 + 1200);
    assert(t.peakBytes == 1600);
    assert(t.maxDim == GpuImageStats.Dim(30, 10));
    assert(t.maxBytes == 1200);
    assert(t.minDim == GpuImageStats.Dim(10, 10));
    assert(t.minBytes == 400);
    t.onFree(1);
    t.onFree(1); // double free is harmless
    assert(t.curBytes == 400);
    assert(t.peakBytes == 1600);
    assert(t.peakCount == 2);
    assert(t.minDim == GpuImageStats.Dim(10, 10));
    assert(t.minBytes == 400);
    t.onAlloc(3, 4, 8, 4);
    assert(t.minDim == GpuImageStats.Dim(4, 8));
    assert(t.minBytes == 128);
    t.onAlloc(2, 2, 3, 4); // smaller resize updates minimum
    assert(t.minDim == GpuImageStats.Dim(2, 3));
    assert(t.minBytes == 24);
    t.onFree(2);
    assert(t.minDim == GpuImageStats.Dim(2, 3));
    assert(t.minBytes == 24);
    t.onAlloc(4, 0, 0, 4); // zero-sized allocation ignored for minimum
    assert(t.minDim == GpuImageStats.Dim(2, 3));
    assert(t.minBytes == 24);
  }

  unittest {
    // Non-RGBA8 images keep their real size; bytes use bytesPerPixel.
    GpuImageStats t;
    t.onAlloc(1, 1280, 720, 1); // R8 luma plane
    t.onAlloc(2, 640, 360, 2); // RG8 chroma plane
    assert(t.curBytes == 1280 * 720 + 640 * 360 * 2);
    assert(t.maxDim == GpuImageStats.Dim(1280, 720));
    assert(t.maxBytes == 1280 * 720);
    assert(t.minDim == GpuImageStats.Dim(640, 360));
    t.onAlloc(1, 1280, 720, 4 * 4); // 4x multisampled RGBA8
    assert(t.curBytes == 1280 * 720 * 16 + 640 * 360 * 2);
    t.onFree(1);
    assert(t.curBytes == 640 * 360 * 2);
  }

  unittest {
    HeapStats h;
    h.sample();
    assert(h.maxGcTotal >= h.maxGcUsed);
  }
} else {
  void telemetryTextureAlloc(uint, int, int, int) {}
  void telemetryTextureFree(uint) {}
  void telemetryRenderbufferAlloc(uint, int, int, int) {}
  void telemetryRenderbufferFree(uint) {}
  void telemetrySampleHeap() {}
  void logMemStats() {}
}

private:

/// Formats a byte count as B, KiB, MiB or GiB, whichever reads best.
string formatBytes(ulong n) {
  import std.format : format;
  enum ulong kib = 1024;
  enum ulong mib = 1024 * 1024;
  enum ulong gib = 1024 * 1024 * 1024;
  if (n < kib) {
    return format("%d B", n);
  }
  if (n < mib) {
    return format("%.2f KiB", n / cast(double) kib);
  }
  if (n < gib) {
    return format("%.2f MiB", n / cast(double) mib);
  }
  return format("%.2f GiB", n / cast(double) gib);
}

unittest {
  assert(formatBytes(0) == "0 B");
  assert(formatBytes(1023) == "1023 B");
  assert(formatBytes(1024) == "1.00 KiB");
  assert(formatBytes(1536) == "1.50 KiB");
  assert(formatBytes(1024 * 1024 - 1) == "1024.00 KiB");
  assert(formatBytes(1024 * 1024) == "1.00 MiB");
  assert(formatBytes(3 * 1024 * 1024 / 2) == "1.50 MiB");
  assert(formatBytes(1024UL * 1024 * 1024) == "1.00 GiB");
  assert(formatBytes(3UL * 1024 * 1024 * 1024 / 2) == "1.50 GiB");
}
