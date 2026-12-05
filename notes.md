- UX design note: since only one dialog may be displayed, it should
show context information necessary from the dialog that initiated it, which usually means
providing more text, e.g. not just "Select file...", but "Select file name to store the exported
video as..."

- need to siplify architecture

- update architecture is difficult to keep in mind, updateView, update, timers etc. need to rethink

- systems, controllers, registered views, and fixed widget hierarchy (root, content, dialog layer, menu layer...)

- widgets creation is quite cumbersome

- events payload are hacky, need to rethink

- event names as strings -> many gc allocations, need to rethink

- controller stack is not really a stack, it's just a collection of handlers, which are somehow traversed as if it's a stack but some direct rerouting was necessary for video updates, need to revise
