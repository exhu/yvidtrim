- UX design note: since only one dialog may be displayed, it should
show context information necessary from the dialog that initiated it, which usually means
providing more text, e.g. not just "Select file...", but "Select file name to store the exported
video as..."

- need to siplify architecture

- update architecture: pull model; any Effects.update / requestUpdate()
  broadcasts Phase 2a update() to all controllers, each pulls its models.

- systems, controllers, registered views, and fixed widget hierarchy (root, content, dialog layer, menu layer...)

- widgets creation is quite cumbersome
