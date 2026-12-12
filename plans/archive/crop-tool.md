# Crop Tool Implementation Plan (`yvidtrim`)

Goal: Add a crop tool to `yvidtrim` with Options dialog controls (`Crop`
checkbox, `x/y/w/h` fields, `pad` filter checkbox, encoder warning,
`Select...` button), a 40% transparent crop overlay on the video viewport,
`-vf crop=...` re-encode export, and an interactive crop area selection
mode with transport-bar hint popup.

## Phases
- [x] Plan created
- [x] [Phase 1: Model, Commands & Re-encode Path](crop-tool-01.md)
- [x] [Phase 2: Options Dialog Crop UI](crop-tool-02.md)
- [x] [Phase 3: Video Crop Overlay & Hint Popup](crop-tool-03.md)
- [x] [Phase 4: Controller Logic, Interactive Selection & Verification](crop-tool-04.md)

## Decisions
- **Crop + Re-encode**: Enabling `Crop` automatically enables `Re-encode`;
  unchecking `Re-encode` automatically unchecks `Crop`.
- **Encoder Workaround**: When cropped `w` or `h` is odd (or `< 2`), show an
  inline warning in Options proposing even dimensions and `pad` filter, plus
  a `"Pad to even (pad filter)"` checkbox.
- **Audio-only**: Crop controls in Options are disabled when `!hasVideo()`.
