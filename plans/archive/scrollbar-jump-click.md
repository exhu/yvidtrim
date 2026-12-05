# Scrollbar track-click "jump" mode

TODO.md item 1: a mouse-down on the scrollbar track (outside the thumb)
currently pages by `visibleSize`. Add a mode where the thumb centres on the
click point and holding the button continues as a thumb drag (scrub). Use it
for yvidtrim's timeline scrollbar.

Decisions:
- Mode lives on `ScrollbarModel` (like `reportOnReleaseOnly`):
  `enum ScrollbarTrackClick { page, jump }`, default `page`.
- Jump mode warps the thumb, then drags until release.

## Phases

| # | File                          | Scope                              | Status |
|---|-------------------------------|------------------------------------|--------|
| 1 | scrollbar-jump-click-01.md    | yguilib mode, tests, guidemo demo  | done   |
| 2 | scrollbar-jump-click-02.md    | yvidtrim timeline, docs, TODO.md   | done   |
