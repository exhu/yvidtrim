# Phase 2. Combobox arrow as an icon, generic caption sizing

Paths are relative to `yguilib/source/yguilib/`.

## Now

`ComboBoxComponent` (`widgets/combobox_comp.d`) holds every caption, so that an
auto-width box fits the widest one, and the arrow style. It has branches in
`widget_painter.d` (`drawComboBox`, `drawComboBoxArrow`) and
`layout_content_size.d`.

## Change

- `TextLabel.sizeCaptions` (`string[]`, `widgets/drawing_comp.d`): captions the
  label may show later; the auto width fits the widest. `calcContentSize` uses
  it through the existing `widestCaption`. Any button or label can use it.
- The box stays a `ButtonBuilder` button with its caption. Its right padding
  grows by `arrow.gap + arrow.width`.
- The arrow is one child of the button, built in `ComboBoxBuilder.build`:
  `IconComponent` with a stroked chevron, `TextLabel("", color)`, fixed size,
  and an `Anchor` reaching into the padding (offsets count from the content
  edge, so `right` is negative).
- Colour: give the arrow its own `StateLook` with the style of the button. It
  then shows the disabled colour, since `isEffectivelyEnabled` includes the
  ancestors, and needs no code in `syncEntry`.
- `syncEntry` sets `sizeCaptions` instead of `combo.captions`.

## Remove

`ComboBoxComponent` with its file and field, both branches, and the painter test
of the chevron (replace it with one in `combobox.d`).

## Check while implementing

- The arrow sinks on a press together with the caption today. `StateLook` limits
  the sink to the bottom padding of its widget, so give the arrow equal top and
  bottom padding of at least `sinkPx`, or it will stay in place.
- `IconComponent` scales a square box, and the chevron is 9 x 4.5: the path
  must be placed in the middle of a square view box.
- `IconStyle` does not affect auto size; the button height came from
  `max(text, arrow.height)`. The text is always higher with today's styles.
- `TextLabel.contentSizeCache` covers the current caption only. `widestCaption`
  runs outside it and measures every caption on each call, as now.

## Tests

- Auto width does not change when another item is selected.
- `items` changed on the model updates the width.
- Disabled, then enabled: the arrow colour follows.
- By hand: guidemo and yvidtrim comboboxes, on a scaled display too.
