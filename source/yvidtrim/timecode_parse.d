/**
 * timecode_parse.d - Parser of the "Jump to timecode" dialog input: plain
 * seconds (`90`, `12.5`), `m:`, `m:s.s`, `h::` and `h:m:s.s`, or a frame
 * number (`f25`, counted from 0).
 */
module yvidtrim.timecode_parse;

/// Result of `parseJumpTimecode`: `error` is empty on success.
struct JumpTimecode {
  /// Parsed time in microseconds (valid for a timecode).
  long us;
  /// Human readable reason of the rejection; empty when parsed.
  string error;
  /// True when a frame number was entered; `frame` holds it instead of `us`.
  bool isFrame;
  /// Parsed frame number (valid when `isFrame`).
  long frame;

  /// True when the text was parsed.
  bool ok() const {
    return error.length == 0;
  }
}

/// Error shown for text that is not a timecode.
enum string invalidTimecodeError = "Invalid timecode";
/// Error shown for minutes or seconds outside [0..60).
enum string rangeTimecodeError = "Minutes and seconds must be below 60";
/// Error shown for `f` not followed by a frame number.
enum string invalidFrameError = "Invalid frame number";

/**
 * Parses `text` (surrounding blanks ignored) into microseconds. Up to three
 * `:`-separated components, the last one may be fractional; empty trailing
 * components count as 0 (`5:` is 5 min, `1::` is 1 h). Only the leftmost
 * component may be 60 or more. A leading `f` or `F` makes the rest a frame
 * number.
 */
JumpTimecode parseJumpTimecode(string text) {
  import std.array : split;
  import std.string : strip;

  const string s = text.strip();
  if (s.length > 0 && (s[0] == 'f' || s[0] == 'F')) {
    return parseFrameNumber(s[1 .. $]);
  }
  const parts = s.split(':');
  if (s.length == 0 || parts.length > 3 || parts[0].length == 0) {
    return JumpTimecode(0, invalidTimecodeError);
  }
  long us = 0;
  foreach (i, part; parts) {
    long partUs = 0;
    const bool isLast = i + 1 == parts.length;
    if (part.length > 0 && !parseComponent(part, isLast, partUs)) {
      return JumpTimecode(0, invalidTimecodeError);
    }
    if (i > 0 && partUs >= 60 * microsPerSecond) {
      return JumpTimecode(0, rangeTimecodeError);
    }
    us = us * 60 + partUs;
  }
  return JumpTimecode(us, null);
}

private:

enum long microsPerSecond = 1_000_000;
/// Longest accepted digit run of one component (avoids overflow).
enum size_t maxDigits = 9;

/// Parses the digits following the `f` prefix.
JumpTimecode parseFrameNumber(string digits) {
  import std.algorithm : all;
  import std.ascii : isDigit;
  import std.conv : to;
  import std.utf : byCodeUnit;

  if (digits.length == 0 || digits.length > maxDigits
      || !digits.byCodeUnit.all!isDigit) {
    return JumpTimecode(0, invalidFrameError);
  }
  return JumpTimecode(0, null, true, digits.to!long);
}

/// Parses digits with an optional fraction (when `allowFraction`) of
/// `part` into microseconds of `result`; false when malformed.
bool parseComponent(string part, bool allowFraction, ref long result) {
  import std.ascii : isDigit;

  long whole = 0;
  long frac = 0;
  long fracScale = microsPerSecond;
  bool inFraction = false;
  size_t digits = 0;
  size_t wholeDigits = 0;
  foreach (c; part) {
    if (c == '.' && allowFraction && !inFraction) {
      inFraction = true;
    } else if (c.isDigit()) {
      digits++;
      if (!inFraction) {
        whole = whole * 10 + (c - '0');
        wholeDigits++;
      } else if (fracScale > 1) {
        fracScale /= 10;
        frac += (c - '0') * fracScale;
      }
    } else {
      return false;
    }
  }
  if (digits == 0 || wholeDigits > maxDigits) {
    return false;
  }
  result = whole * microsPerSecond + frac;
  return true;
}

unittest {
  void ok(string text, long us) {
    const r = parseJumpTimecode(text);
    assert(r.ok && r.us == us, text);
  }

  void bad(string text, string error) {
    const r = parseJumpTimecode(text);
    assert(!r.ok && r.error == error, text);
  }

  ok("90", 90_000_000);
  ok("12.5", 12_500_000);
  ok(" 0.001 ", 1000);
  ok("75", 75_000_000);
  ok("1:", 60_000_000);
  ok("1:30.5", 90_500_000);
  ok("1::", 3_600_000_000);
  ok("1:2:3.5", 3_723_500_000);
  ok("00:01:02.250", 62_250_000);
  ok("100:59.9", 6_059_900_000);
  ok(".5", 500_000);

  bad("", invalidTimecodeError);
  bad("abc", invalidTimecodeError);
  bad("-1", invalidTimecodeError);
  bad("1e3", invalidTimecodeError);
  bad(":5", invalidTimecodeError);
  bad("1:2:3:4", invalidTimecodeError);
  bad("1.5:2", invalidTimecodeError);
  bad(".", invalidTimecodeError);
  bad("1.2.3", invalidTimecodeError);
  bad("60:60", rangeTimecodeError);
  bad("1:75", rangeTimecodeError);
  bad("1:60.0", rangeTimecodeError);
  bad("1:61:2", rangeTimecodeError);

  void frame(string text, long number) {
    const r = parseJumpTimecode(text);
    assert(r.ok && r.isFrame && r.frame == number, text);
  }

  frame("f25", 25);
  frame(" F0 ", 0);
  bad("f", invalidFrameError);
  bad("f-1", invalidFrameError);
  bad("f 25", invalidFrameError);
  bad("f1.5", invalidFrameError);
  bad("f1234567890", invalidFrameError);
}
