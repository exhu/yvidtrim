module yguilib.controller.internal.controller_stack;

package(yguilib):

import yguilib.internal.allochelpers : ReusableArray, SmallBuffer;
import yguilib.controller : Controller;

/// Storage of the ordered controller list (`ControllerList`): oldest at
/// index 0, newest (active) last.
struct ControllerStackStorage {
  void push(Controller c) {
    assert(c !is null, "Controller must not be null");
    assert(!inTransition, "Re-entrant ControllerStackStorage mutation");
    assert(!contains(c), "Controller already on stack");
    inTransition = true;
    scope (exit) inTransition = false;
    stack.push(c);
    c.onPush();
  }

  void pop() {
    assert(!inTransition, "Re-entrant ControllerStackStorage mutation");
    if (stack.empty) {
      return;
    }
    inTransition = true;
    scope (exit) inTransition = false;
    Controller c = stack.back();
    stack.popBack();
    c.onPop();
  }

  /// Returns the top controller, or null if the stack is empty.
  Controller activeOrNull() {
    if (!stack.empty) {
      return stack.back();
    }
    return null;
  }

  bool empty() const {
    return stack.empty;
  }

  size_t length() const {
    return stack.length;
  }

  /// Copies active controllers (bottom to top) into `dst`.
  void snapshot(ref SmallBuffer!(Controller, 16) dst) {
    dst.clear();
    foreach (c; stack[]) {
      dst.push(c);
    }
  }

  inout(Controller) opIndex(size_t i) inout {
    assert(i < stack.length);
    return stack[i];
  }

  int opApply(scope int delegate(Controller) dg) {
    SmallBuffer!(Controller, 16) snap;
    snapshot(snap);
    foreach (c; snap[]) {
      if (int res = dg(c)) {
        return res;
      }
    }
    return 0;
  }

  bool contains(in Controller c) const {
    foreach (entry; stack[]) {
      if (entry is c) {
        return true;
      }
    }
    return false;
  }

private:
  ReusableArray!Controller stack;
  bool inTransition = false;
}

// Verifies ControllerStackStorage push, pop, order, snapshot, and guards.
unittest {
  import core.exception : AssertError;
  import std.exception : assertThrown;
  import yguilib.events : AppEvent;
  import yguilib.controller : Effects, HandleResult;
  import yguilib.timers : TimerId;
  import yguilib.widget : Widget;

  class TrackController : Controller {
    string[]* log;
    string name;
    void delegate() onPushHook;
    void delegate() onPopHook;

    this(string name, string[]* log) {
      assert(log !is null);
      this.name = name;
      this.log = log;
    }

    override HandleResult handleEvent(AppEvent ev) {
      return HandleResult.nothing();
    }

    override bool updateView() {
      return false;
    }

    override Effects update() {
      return Effects();
    }

    override Effects onTimer(TimerId id, float dt) {
      return Effects();
    }

    override void onPush() {
      *log ~= name ~ ":onPush";
      if (onPushHook !is null) {
        onPushHook();
      }
    }

    override void onPop() {
      *log ~= name ~ ":onPop";
      if (onPopHook !is null) {
        onPopHook();
      }
    }

    @property override bool inputUnderModal() const {
      return false;
    }

    override void sendAppEvent(AppEvent ev) {
    }

    override void onWidgetReleased(Widget w) {
    }
  }

  string[] log;
  ControllerStackStorage stack;
  assert(stack.empty());
  assert(stack.length == 0);

  // Empty pop is a safe no-op.
  stack.pop();
  assert(stack.empty());

  auto c1 = new TrackController("c1", &log);
  auto c2 = new TrackController("c2", &log);
  auto c3 = new TrackController("c3", &log);

  // Push + pop.
  stack.push(c1);
  assert(stack.activeOrNull() is c1);
  assert(stack.length == 1);
  stack.pop();
  assert(stack.empty());
  assert(log == ["c1:onPush", "c1:onPop"]);

  // c1 -> c2 -> c3.
  log = null;
  stack.push(c1);
  stack.push(c2);
  stack.push(c3);
  assert(stack.length == 3);
  assert(stack[0] is c1);
  assert(stack[1] is c2);
  assert(stack[2] is c3);

  // opApply order (bottom to top) and early break.
  Controller[] visited;
  foreach (c; stack) {
    visited ~= c;
  }
  assert(visited.length == 3);
  assert(visited[0] is c1 && visited[1] is c2 && visited[2] is c3);

  visited = null;
  foreach (c; stack) {
    visited ~= c;
    if (c is c2) {
      break;
    }
  }
  assert(visited.length == 2);
  assert(visited[0] is c1 && visited[1] is c2);

  // Duplicate push guard.
  assertThrown!AssertError(stack.push(c1));

  stack.pop();
  assert(stack.activeOrNull() is c2);
  stack.pop();
  assert(stack.activeOrNull() is c1);
  stack.pop();
  assert(stack.empty());
  assert(stack.activeOrNull() is null);

  assert(log == [
    "c1:onPush",
    "c2:onPush",
    "c3:onPush",
    "c3:onPop",
    "c2:onPop",
    "c1:onPop"
  ]);

  // Re-entrancy guard during onPush / onPop.
  auto reent = new TrackController("reent", &log);
  reent.onPushHook = () {
    stack.push(c1);
  };
  assertThrown!AssertError(stack.push(reent));
  assert(stack.activeOrNull() is reent);
  reent.onPushHook = null;

  reent.onPopHook = () {
    stack.pop();
  };
  assertThrown!AssertError(stack.pop());
  assert(stack.empty());
}
