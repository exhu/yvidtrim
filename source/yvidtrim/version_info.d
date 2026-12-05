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

/// Project home page shown in the help popup and `--version` output.
enum string yvidtrimRepoUrl = "https://github.com/exhu/yvidtrim";

/// Returns the UTC build date (`YYYY-MM-DD`) embedded at build time.
string yvidtrimBuildDate() {
  return buildDate;
}

/// Formats `<banner> - <date>\n<url>`, omitting ` - <date>` when `date` is
/// empty or `unknown`.
string formatAboutText(string banner, string date, string url) {
  import std.string : strip;

  const string cleanDate = date.strip();
  if (cleanDate.length == 0 || cleanDate == "unknown") {
    return banner ~ "\n" ~ url;
  }
  return banner ~ " - " ~ cleanDate ~ "\n" ~ url;
}

/// Returns the version banner with build date and repository URL.
string yvidtrimAboutText() {
  return formatAboutText(
    yvidtrimVersionBanner(), yvidtrimBuildDate(), yvidtrimRepoUrl
  );
}

private:

static if (__traits(compiles, { import yvidtrim_build_version; })) {
  import yvidtrim_build_version : buildSemver, buildVcsTag;
} else {
  enum string buildSemver = "0.1.0";
  enum string buildVcsTag = "unknown";
}

static if (__traits(compiles, { import yvidtrim_build_date; })) {
  import yvidtrim_build_date : buildDate;
} else {
  enum string buildDate = "unknown";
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
  assert(yvidtrimVcsTag().length > 0 && yvidtrimVcsTag() != "unknown");
  assert(yvidtrimVersion() == yvidtrimSemver() ~ "+" ~ yvidtrimVcsTag());
  assert(yvidtrimVersionBanner() == "yvidtrim " ~ yvidtrimVersion());
}

unittest {
  import std.algorithm.searching : canFind, startsWith;

  assert(
    formatAboutText("yvidtrim 0.7.0", "2026-12-05", "https://x")
      == "yvidtrim 0.7.0 - 2026-12-05\nhttps://x"
  );
  assert(
    formatAboutText("yvidtrim 0.7.0", "", "https://x")
      == "yvidtrim 0.7.0\nhttps://x"
  );
  assert(
    formatAboutText("yvidtrim 0.7.0", " unknown ", "https://x")
      == "yvidtrim 0.7.0\nhttps://x"
  );
  const string about = yvidtrimAboutText();
  assert(about.startsWith(yvidtrimVersionBanner()));
  assert(about.canFind(yvidtrimRepoUrl));
  assert(yvidtrimBuildDate().length == 10);
  assert(about.canFind(" - " ~ yvidtrimBuildDate() ~ "\n"));
}
