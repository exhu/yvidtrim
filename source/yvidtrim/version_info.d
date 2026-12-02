/// Application semantic version and build VCS tag helpers.
module yvidtrim.version_info;

public:

/// Returns the semantic version string embedded at build time.
string yvidtrimSemver() {
  return buildSemver;
}

/// Returns the git VCS tag/hash embedded at build time.
string yvidtrimVcsTag() {
  return buildVcsTag;
}

/// Formats `semver` and `vcsTag` as `<semver>` or `<semver>+<vcsTag>`.
string formatVersionString(string semver, string vcsTag) {
  import std.string : strip;

  const string cleanSemver = semver.strip();
  const string cleanTag = vcsTag.strip();
  if (cleanTag.length == 0 || cleanTag == "unknown") {
    return cleanSemver;
  }
  return cleanSemver ~ "+" ~ cleanTag;
}

/// Returns the full version string (`<semver>[+<vcsTag>]`).
string yvidtrimVersion() {
  return formatVersionString(yvidtrimSemver(), yvidtrimVcsTag());
}

/// Returns the banner string (`yvidtrim <version>`).
string yvidtrimVersionBanner() {
  return "yvidtrim " ~ yvidtrimVersion();
}

private:

static if (__traits(compiles, { import yvidtrim_build_version; })) {
  import yvidtrim_build_version : buildSemver, buildVcsTag;
} else {
  enum string buildSemver = "0.1.0";
  enum string buildVcsTag = "unknown";
}

unittest {
  assert(formatVersionString("0.1.0", "4d3da8c") == "0.1.0+4d3da8c");
  assert(
    formatVersionString("0.1.0", "4d3da8c-dirty") == "0.1.0+4d3da8c-dirty"
  );
  assert(formatVersionString("0.1.0", "") == "0.1.0");
  assert(formatVersionString("0.1.0", "unknown") == "0.1.0");
  assert(formatVersionString("  0.1.0\n", " 4d3da8c \t") == "0.1.0+4d3da8c");
  assert(formatVersionString(" 0.1.0 ", " unknown ") == "0.1.0");
  assert(yvidtrimSemver() == "0.1.0");
  assert(yvidtrimVcsTag().length > 0 && yvidtrimVcsTag() != "unknown");
  assert(yvidtrimVersion() == yvidtrimSemver() ~ "+" ~ yvidtrimVcsTag());
  assert(yvidtrimVersionBanner() == "yvidtrim " ~ yvidtrimVersion());
}
