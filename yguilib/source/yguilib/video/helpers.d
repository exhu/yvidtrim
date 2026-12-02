/// Video playback helper functions.
module yguilib.video.helpers;

/// Returns the progress bar upper bound in milliseconds (last frame PTS).
long progressMaxMs(long durationUs, int fps) pure nothrow @nogc @safe {
  import std.algorithm.comparison : max;

  assert(fps > 0, "fps must be positive");
  return max(0L, (durationUs - 1_000_000 / fps) / 1000);
}

unittest {
  assert(progressMaxMs(60_000_000, 25) == 59_960);
  assert(progressMaxMs(40_000, 25) == 0);
  assert(progressMaxMs(10_000, 25) == 0);
  assert(progressMaxMs(1_000_000, 30) == 966);
}
