- UX design note: since only one dialog may be displayed, it should
show context information necessary from the dialog that initiated it, which usually means
providing more text, e.g. not just "Select file...", but "Select file name to store the exported
video as..."

- need to siplify architecture

- update architecture: pull model; any Effects.update / requestUpdate()
  broadcasts Phase 2a update() to all controllers, each pulls its models.

- systems, controllers, registered views, and fixed widget hierarchy (root, content, dialog layer, menu layer...)

- widgets creation is quite cumbersome

- llm generated a mixin to construct builders, need to investigate, looks like
each builder repeat the same component helper methods, need to find out better
way, because mixins mean generated code duplication

- the initial design where dependent updates are postponed to next frame is
constantly circumvented by llm: it moves composite control logic to systems and
updates visible widgets multiple times as system phases change to make a
finished layout in one frame, instead of postponing via update events through
the queue. The same case for tabcontrol logic -- it adds a system to coordinate
model updates of tab and page switcher.

- switch back to dub as primary build tool -- now it builds faster than meson + ninja,
probably because there were 400+ targets that were created for each test before.

- look what keyScope means in the code
