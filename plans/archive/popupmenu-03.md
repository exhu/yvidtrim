# Phase 3: guidemo Popup Menu page, docs, TODO

Overview: `plans/popupmenu.md`. Read `AGENTS.md`, `codestyle.md`,
`ARCHITECTURE.md`, the `gui-widget` skill and
`yguilib/source/yguilib/controls/popup_menu.d` first. Use skill scripts,
not raw grep/find.

Page wiring pattern: copy the Text Edit page
(`source/guidemo/pages/textedit_page.d`, `textedit_controller.d`,
`registerTextEditPage` in `source/guidemo/guidemoapp.d`, `DemoPage` and
metadata in `source/guidemo/model.d`, `makeSectionCard` in
`source/guidemo/common.d`).

Deliverables:
1. `DemoPage.popupMenu` at the end, meta `("Popup Menu", "Popup Menu")`;
   `PopupMenuPageModel : VersionedModel` with `string lastEvent`,
   `uint activations`, `bool clipboardHasText`-style toggle used to
   enable/disable an item.
2. `pages/popupmenu_page.d`: two section cards with right-clickable areas
   (`.onMouseDown` events; controller checks `buttons == 3`):
   - "Edit" area: a Cut/Copy/Paste/separator/Select All menu with
     shortcut hints (`Ctrl+X`, ...); Paste enabled state follows the model
     toggle (a `ButtonBuilder` toggles it).
   - "File" area: a longer menu (New/Open/Save/Save As/separator/Close,
     one permanently disabled) to show clamping near window edges.
   - a log label showing `lastEvent` and the activation count, and a hint
     text describing keys (Up/Down/Home/End/Enter/Esc) and click-outside.
   Menus are built last in the page root (page roots are full-window) so
   their layers cover the page; the global tooltip layer stays on top.
3. `pages/popupmenu_controller.d`: opens the matching menu at
   `windowX/windowY` on right press; handles `actionEvent`s (log id via
   `menu.itemId`) and `closedEvent`; syncs `itemEnabled` from the model
   in `update()`/`updateView()`; syncs status like other pages.
4. Register (`registerPopupMenuPage`), update the key-binding header
   comment in `guidemoapp.d`, add files to `guidemo_lib_src` in the
   top-level `meson.build` (alphabetical), fix tests that count pages.
5. Headless unittest in the controller: right press opens the menu,
   activation logs the id and increments the count, the toggle disables
   Paste, Esc while open closes the menu and does not quit guidemo.
6. `ARCHITECTURE.md`: add `popup_menu.d` to the `controls/` list, the page
   to the guidemo pages note, and a short **Popup menu** paragraph (layer
   catcher, controller pushed while open consumes keys, built-in
   `PopupMenuSystem` clamps; menu never takes focus). Keep < 250 lines.
7. Remove item 1 (popup menu) from `TODO.md`; leave the rest.

Verify: both overview commands pass; smoke-run
`rdmd .agents/skills/build-and-test/scripts/run_verify.d --run guidemo`
with a timeout (only check it starts cleanly). Report files changed.
