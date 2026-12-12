/**
 * Input context stack and `InputMode` classification for scoped key binding
 * resolution. Main-thread only.
 */
module yguilib.commands.context;

import yguilib.internal.allochelpers : SmallBuffer;

/// Always-active context evaluated last; never blocked by lower barriers.
enum string globalInputContext = "global";
/// Default base context present at the bottom of every `InputContextStack`.
enum string mainInputContext = "main";
/// Context pushed while a modal dialog is open.
enum string dialogInputContext = "dialog";
/// Context pushed while a viewport has captured input.
enum string capturedInputContext = "captured";

/// Coarse classification of the UI's current input mode.
enum InputMode {
  normal,
  widgetFocus,
  modalDialog,
  capturedViewport,
}

/// One entry on an `InputContextStack`.
struct InputContext {
  /// Non-empty context name (never `globalInputContext`).
  string name;
  /// When true, contexts below this entry are inactive for key resolution.
  bool blocksLower;
}

/**
 * Stack of active input contexts, ordered bottom to top. Always starts with
 * `[InputContext(mainInputContext, false)]` at index 0, which cannot be
 * popped. Main-thread only.
 */
final class InputContextStack {
  /// Constructs a stack containing only the base `mainInputContext`.
  this() {
    fEntries = [InputContext(mainInputContext, false)];
  }

  /// Pushes `name` onto the top of the stack. Asserts `name` is non-empty
  /// and not `globalInputContext`.
  void push(string name, bool blocksLower) {
    assert(name.length > 0, "input context name must not be empty");
    assert(
      name != globalInputContext,
      "globalInputContext is always active and must not be pushed"
    );
    fEntries ~= InputContext(name, blocksLower);
  }

  /// Removes the topmost entry matching `name` and returns true, or false if
  /// not found. Refuses to pop the base `mainInputContext` at index 0
  /// (returns false).
  bool pop(string name) {
    size_t i = fEntries.length;
    while (i > 0) {
      i--;
      if (fEntries[i].name == name) {
        if (i == 0) {
          return false;
        }
        fEntries = fEntries[0 .. i] ~ fEntries[i + 1 .. $];
        return true;
      }
    }
    return false;
  }

  /// True if `name` is `globalInputContext` or present anywhere on the stack.
  bool has(string name) const {
    if (name == globalInputContext) {
      return true;
    }
    foreach (const e; fEntries) {
      if (e.name == name) {
        return true;
      }
    }
    return false;
  }

  /// True if any entry on the stack has `blocksLower == true`.
  bool hasBlocking() const {
    foreach (const e; fEntries) {
      if (e.blocksLower) {
        return true;
      }
    }
    return false;
  }

  /// Returns the stack entries from bottom (index 0) to top.
  const(InputContext)[] getEntries() const {
    return fEntries;
  }

  /// True if `name` is `globalInputContext` or appears in the active
  /// (unblocked) top portion of the stack.
  bool isNameActive(string name) const {
    if (name == globalInputContext) {
      return true;
    }
    foreach_reverse (const e; fEntries) {
      if (e.name == name) {
        return true;
      }
      if (e.blocksLower) {
        break;
      }
    }
    return false;
  }

package(yguilib):
  /// Clears `outNames` and fills it with active context names in priority
  /// order (top to bottom, deduplicated, stopping after the first entry with
  /// `blocksLower == true`), followed by `globalInputContext`.
  void collectActiveNames(ref SmallBuffer!(string, 16) outNames) const {
    outNames.clear();
    foreach_reverse (const e; fEntries) {
      outNames.addUnique(e.name);
      if (e.blocksLower) {
        break;
      }
    }
    outNames.addUnique(globalInputContext);
  }

private:
  invariant {
    assert(fEntries.length >= 1);
    assert(fEntries[0].name == mainInputContext);
  }

  InputContext[] fEntries;
}

// Base main context, push/pop, and refusal to pop base main.
unittest {
  auto stack = new InputContextStack();
  assert(stack.getEntries().length == 1);
  assert(stack.getEntries()[0] == InputContext(mainInputContext, false));
  assert(stack.has(mainInputContext));
  assert(stack.has(globalInputContext));
  assert(!stack.has(dialogInputContext));
  assert(!stack.hasBlocking());
  assert(stack.isNameActive(mainInputContext));
  assert(stack.isNameActive(globalInputContext));
  assert(!stack.isNameActive(dialogInputContext));

  // Refuses to pop the base main context at index 0.
  assert(!stack.pop(mainInputContext));
  assert(stack.getEntries().length == 1);
  assert(!stack.pop("nonexistent"));

  // Push and pop a context.
  stack.push(capturedInputContext, false);
  assert(stack.getEntries().length == 2);
  assert(stack.has(capturedInputContext));
  assert(!stack.hasBlocking());
  assert(stack.pop(capturedInputContext));
  assert(!stack.has(capturedInputContext));
  assert(stack.getEntries().length == 1);
}

// collectActiveNames priority order, blocksLower barrier, global always last.
unittest {
  auto stack = new InputContextStack();
  SmallBuffer!(string, 16) active;

  stack.collectActiveNames(active);
  assert(active[] == [mainInputContext, globalInputContext]);

  // Non-blocking context stacks above main.
  stack.push("timeline", false);
  stack.collectActiveNames(active);
  assert(active[] == ["timeline", mainInputContext, globalInputContext]);
  assert(stack.isNameActive("timeline"));
  assert(stack.isNameActive(mainInputContext));
  assert(stack.isNameActive(globalInputContext));

  // Blocking context stops lower contexts, but global is still appended.
  stack.push(dialogInputContext, true);
  assert(stack.hasBlocking());
  stack.collectActiveNames(active);
  assert(active[] == [dialogInputContext, globalInputContext]);
  assert(stack.isNameActive(dialogInputContext));
  assert(stack.isNameActive(globalInputContext));
  assert(!stack.isNameActive("timeline"));
  assert(!stack.isNameActive(mainInputContext));

  // Non-blocking context above a blocking context: both are active, lower not.
  stack.push("dialogSearch", false);
  stack.collectActiveNames(active);
  assert(active[] == ["dialogSearch", dialogInputContext, globalInputContext]);
  assert(stack.isNameActive("dialogSearch"));
  assert(stack.isNameActive(dialogInputContext));
  assert(!stack.isNameActive("timeline"));
  assert(!stack.isNameActive(mainInputContext));
}

// Out-of-order pop and duplicate names.
unittest {
  auto stack = new InputContextStack();
  stack.push("a", false);
  stack.push("b", true);
  stack.push("c", false);

  // Pop middle entry out of order.
  assert(stack.pop("b"));
  assert(!stack.has("b"));
  assert(!stack.hasBlocking());
  assert(stack.getEntries().length == 3);
  assert(stack.getEntries()[0].name == mainInputContext);
  assert(stack.getEntries()[1].name == "a");
  assert(stack.getEntries()[2].name == "c");

  // Duplicate name: pops topmost first, deduplicates in collectActiveNames.
  stack.push("a", false);
  SmallBuffer!(string, 16) active;
  stack.collectActiveNames(active);
  assert(active[] == ["a", "c", mainInputContext, globalInputContext]);

  assert(stack.pop("a"));
  assert(stack.has("a"));
  assert(stack.pop("a"));
  assert(!stack.has("a"));

  // Duplicate main above index 0 can be popped, base index 0 cannot.
  stack.push(mainInputContext, false);
  assert(stack.pop(mainInputContext));
  assert(!stack.pop(mainInputContext));
  assert(stack.getEntries()[0].name == mainInputContext);
}
