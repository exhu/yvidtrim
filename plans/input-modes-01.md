# Phase 01: Input Context Stack & `InputMode` Core

## Goal
Introduce the input context stack (`InputContext`, `InputContextStack`),
`InputMode`, per-context `KeyBinding` scoping, and context-aware resolution in
`CommandKeySystem` and `UiSystem`. Keep `UiSystem.getModalActive()` and
`Controller.getInputUnderModal()` working in this phase so existing callers
compile and pass; Phase 02 will migrate and remove them.

## Guidelines
- Read `codestyle.md` before editing: 2-space indent, 80-column max line
  length, no overloaded functions, no default parameter values, `getXxx`/
  `setXxx` accessors, non-null assertions and `invariant` blocks.
- Keep `yguilib/` completely independent of `source/yvidtrim/` and
  `source/guidemo/`.

## Tasks

### 1. New module: `yguilib/source/yguilib/commands/context.d`
- Module `yguilib.commands.context`.
- Built-in context name constants:
  - `enum string globalInputContext = "global";`
  - `enum string mainInputContext = "main";`
  - `enum string dialogInputContext = "dialog";`
  - `enum string capturedInputContext = "captured";`
- `enum InputMode`:
  - `normal`
  - `widgetFocus`
  - `modalDialog`
  - `capturedViewport`
- `struct InputContext`:
  - `string name;`
  - `bool blocksLower;`
- `final class InputContextStack`:
  - Starts with `[InputContext(mainInputContext, false)]`.
  - `void push(string name, bool blocksLower)`: asserts `name.length > 0` and
    `name != globalInputContext`; appends `InputContext(name, blocksLower)`.
  - `bool pop(string name)`: removes the topmost entry matching `name` and
    returns `true`, or `false` if not found. Refuses to pop the base
    `mainInputContext` if it is the sole entry at index 0 (assert or return
    `false` — document clearly; returning `false` for base `main` if index 0
    is safest).
  - `bool has(string name) const`: true if `name == globalInputContext` or
    present on the stack.
  - `bool hasBlocking() const`: true if any entry on the stack has
    `blocksLower == true`.
  - `const(InputContext)[] getEntries() const`: returns the stack entries
    (bottom to top).
  - `void collectActiveNames(ref SmallBuffer!(string, 16) outNames) const`:
    clears `outNames`, walks stack from top to bottom pushing each `name`
    (deduplicating if needed) and stopping after the first entry with
    `blocksLower == true`, then pushes `globalInputContext`.
  - `bool isNameActive(string name) const`: true if `name == globalInputContext`
    or `name` appears in the active (unblocked) portion of the stack.
- Add thorough `unittest`s in `context.d` covering base `main`, push/pop,
  `blocksLower` stopping lower contexts, `global` always appended, and
  out-of-order pop.

### 2. Update `yguilib/source/yguilib/commands/registry.d`
- Add `string context;` field to `KeyBinding` (keep `bool underModal;` only if
  needed for Phase 01 compilation of existing callers, or normalize: if
  `b.context.length == 0`, set `b.context = b.underModal ? globalInputContext
  : mainInputContext` inside `bindKey` so existing callers keep working until
  Phase 02 removes `underModal`!).
- Scope the duplicate-chord assertion in `bindKey`:
  only assert conflict when `ob.context == b.context && ob.release == b.release
  && sameChord(ob.chord, b.chord)`.
- Add:
  ```d
  const(KeyBinding)* findKeyBindingInContexts(
    in AppEvent.KeyData k,
    bool release,
    in string[] activeContexts
  ) const
  ```
  Iterates `activeContexts` in priority order (index 0 first) and returns the
  first matching binding in that context, or `null`.
- Keep `findKeyBinding(in AppEvent.KeyData k, bool release)` for existing
  tests until Phase 02 migrates them.
- Add `unittest`s for same chord bound in different contexts (`main` vs
  `captured` vs `global`), priority order, and same-context conflict.

### 3. Update `yguilib/source/yguilib/uisystem.d` and `uisystem_impl.d`
- Add input context stack & `InputMode` methods to `UiSystem` interface:
  - `void pushInputContext(string name, bool blocksLower);`
  - `bool popInputContext(string name);`
  - `bool hasInputContext(string name) const;`
  - `bool hasBlockingInputContext() const;`
  - `const(InputContext)[] getInputContexts() const;`
  - `InputMode getInputMode();`
- Implement in `UiSystemImpl` using an `InputContextStack fInputContexts`:
  - `getInputMode()`:
    - if `hasInputContext(dialogInputContext) || getModalActive()` ->
      `InputMode.modalDialog`
    - else if `hasInputContext(capturedInputContext)` ->
      `InputMode.capturedViewport`
    - else if `getFocusedWidget() !is null` -> `InputMode.widgetFocus`
    - else -> `InputMode.normal`
  - Expose `InputContextStack` (package-private) to `CommandKeySystem`.

### 4. Update `yguilib/source/yguilib/commands/internal/command_key_system.d`
- Accept `InputContextStack` (alongside `ModalQuery` temporarily for Phase 01:
  if `fModalActive()` is true and `dialogInputContext` is not yet on the stack,
  treat `dialogInputContext` as blocking `main` so existing modal tests pass
  before Phase 02).
- Use `fContexts.collectActiveNames(active)` +
  `fRegistry.findKeyBindingInContexts(k, false/true, active[])`.
- Store `string context` in `Held` struct. Before handling a key or when
  contexts change, if any held entry's context is no longer active
  (`!fContexts.isNameActive(h.context)`), release it (fire
  `CommandPhase.release`). Also provide a package-private
  `releaseInactiveHeld()` called from `UiSystemImpl.pushInputContext` /
  `popInputContext` so held keys release immediately on context switch!
- Add `unittest`s for context priority, blocking lower contexts, `global`
  always firing under a blocking context, and releasing held keys on context
  switch.

## Verification
Run:
```bash
rdmd .agents/skills/build-and-test/scripts/run_verify.d --checks
```
All static checks, C tests, and D builds/unittests must pass.
