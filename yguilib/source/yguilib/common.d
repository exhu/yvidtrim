/**
 * common.d - Small public utilities shared across `yguilib` packages and
 * applications.
 */
module yguilib.common;

/**
 * Formats a byte count using IEC power-of-2 units (`B`, `KiB`, `MiB`, `GiB`,
 * `TiB`, `PiB`, `EiB`), e.g. `17 B`, `3 KiB`, `1.2 GiB`.
 */
string formatByteSize(ulong bytes) {
  import std.algorithm.searching : endsWith;
  import std.format : format;

  static immutable string[] units = [
    "B", "KiB", "MiB", "GiB", "TiB", "PiB", "EiB"
  ];
  double value = bytes;
  size_t unit = 0;
  // Not 1024: `1023.7 KiB` would be rounded to `1024 KiB`.
  while (value >= 1023.5 && unit + 1 < units.length) {
    value /= 1024;
    unit += 1;
  }
  string text = format("%.*f", value < 9.95 ? 1 : 0, value);
  if (text.endsWith(".0")) {
    text = text[0 .. $ - 2];
  }
  return text ~ " " ~ units[unit];
}

unittest {
  assert(formatByteSize(0) == "0 B");
  assert(formatByteSize(1023) == "1023 B");
  assert(formatByteSize(1024) == "1 KiB");
  assert(formatByteSize(3 * 1024 + 10) == "3 KiB");
  assert(formatByteSize(1536) == "1.5 KiB");
  assert(formatByteSize(10_200) == "10 KiB");
  assert(formatByteSize(1024 * 1024 - 1) == "1 MiB");
  assert(formatByteSize(1_288_490_189) == "1.2 GiB");
  assert(formatByteSize(1UL << 40) == "1 TiB");
  assert(formatByteSize(ulong.max) == "16 EiB");
}
