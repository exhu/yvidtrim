# Build date and GitHub URL in help popup and `--version`

Source: TODO.md item 1 ("add github url and build date (like in
CHANGELOG.md) yvidtrim help popup near the version text"), plus a user
request to print the same info for `--version`.

Decisions:
- Date = UTC build date `YYYY-MM-DD`, regenerated every ninja build via
  Meson `vcs_tag` (like the git hash).
- URL = plain text line `https://github.com/exhu/yvidtrim`, no clickable
  button.
- Format (CHANGELOG-heading style):
  ```
  yvidtrim 0.7.0+abc1234 - 2026-12-05
  https://github.com/exhu/yvidtrim
  ```
- Media Info popup keeps the short banner.

## Phases

| Phase | File                                   | Status  |
|-------|----------------------------------------|---------|
| 01    | [about-info-01.md](about-info-01.md)   | done    |
