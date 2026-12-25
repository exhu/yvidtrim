# Phase 4: turn it on, check it, document it

Overview: [font-fallback.md](font-fallback.md). Needs phases 1-3.

## Turn on

- `Window.create` (`yguilib/source/yguilib/window.d`) gives its renderer the
  finder from `render/internal/system_fonts.d`.
- Windows made by unit tests must not use system fonts. Skip it under
  `version (unittest)`; the tests of phase 2 set their own finder.

## guidemo

Add a label and a text edit with mixed text to the text label and text edit
pages, for example:

```
clip 日本語 한국어 العربية हिन्दी Ελληνικά ☂ 😀.mp4
```

## Check by eye

Ask the user to run it, or take a screenshot with an offscreen driver (tests
on the live desktop have crashed KWin):

- Baselines match at UI scale 1, 1.5 and 2, and after zooming.
- Tall glyphs are not cut off: the line keeps the height of the primary font
  (fact 4) and `clipContents` is on. If marks are cut, let the clip rect of
  text grow by the overhang; do not change the line height.
- Wrapping, ellipsis, tooltips, outlined text and Canvas text.
- Caret, selection and clicks in the text edit. For Arabic only check that
  nothing crashes: the caret assumes left-to-right.
- yvidtrim: open a file with such a name, then check the title, the labels and
  the export dialog.
- The first frame with a new script: the lookup and opening the font should
  take a few ms. If a frame is visibly late, report it and do not add threads.

## Docs

- `ARCHITECTURE.md` (keep it under 250 lines; it has 248): `system_fonts`,
  the fontconfig wrapper, and the rule "ensure coverage before layout".
- `CHANGELOG.md`, under Unreleased / Added.
- `documentation/gui-arc-review.md`: 8.4 and step 6 of section 9.
- `TODO.md`: propose an item for color emoji.
- Set all phases to done in the overview. Ask the user before moving the plan
  to `plans/archive/`.

## Done when

`run_verify.d --checks` passes and the user has approved the look.
