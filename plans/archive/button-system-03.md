# Phase 3. Use `StateLook` in the checkbox

This proves that the component is reusable. The checkbox `box` gets a
`StateLook` built from `CheckboxStyle`; `CheckboxEntry.sync()` sets
`isChecked` and the mark, and no longer picks box colours. Visible change: the
box fades when pressed instead of switching at once.
