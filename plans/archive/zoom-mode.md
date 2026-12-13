# yvidtrim zoom mode

`TODO.md` zoom item: 1:1 and custom zoom with panning and scrollbars,
multitouch zoom, status bar. Crop mode works in the same zoom.

## Phases

| Phase | File                 | Content                          | Status  |
|-------|----------------------|----------------------------------|---------|
| 1     | `zoom-mode-01.md`    | yguilib: zoom fit, pinch events  | done    |
| 2     | `zoom-mode-02.md`    | yvidtrim: zoom, pan, scrollbars  | done    |
| 3     | `zoom-mode-03.md`    | status bar, docs                 | done    |

## Behaviour
- Modes: fit (startup default, as today) and fixed scale, centered.
- 100% = one video pixel per physical screen pixel. Non-square pixels: 100%
  is the source height 1:1.
- `1` = 100%, `2` = fit. `-` and `=`/`+` (also keypad, auto-repeat) and the
  wheel step along `2^(k/4)`, so 50/100/200% are hit exactly. From fit the
  first step goes to the next ladder value.
- Range: `min(10%, fit)` to 3200%. Wheel and pinch zoom around the pointer,
  keys around the view center. Pinch is continuous (no ladder).
- Pan: left or middle drag. Scrollbars appear only for an axis that does not
  fit, and take space from the video instead of covering it.
- Crop mode: handles and move as now; a left drag outside the crop rect, or a
  middle drag, pans.
- Status bar below the transport bar: `47%`, `Reencode` or `Smartcut`, and an
  audio kept/dropped icon with a tooltip. Hidden with the other chrome.
