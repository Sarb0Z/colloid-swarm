---
trigger: glob
globs: '**/*.py, **/*.pyi, **/*.ts, **/*.tsx, **/*.js, **/*.jsx, **/*.mjs, **/*.cjs, **/*.go, **/*.rs, **/*.lua, **/*.rb, **/*.java, **/*.kt, **/*.swift, **/*.dart, **/*.c, **/*.cc, **/*.cpp, **/*.h, **/*.cs, **/*.php, **/*.sh, **/*.sql, **/*.vue, **/*.svelte'
paths:
  - '**/*.py'
  - '**/*.pyi'
  - '**/*.ts'
  - '**/*.tsx'
  - '**/*.js'
  - '**/*.jsx'
  - '**/*.mjs'
  - '**/*.cjs'
  - '**/*.go'
  - '**/*.rs'
  - '**/*.lua'
  - '**/*.rb'
  - '**/*.java'
  - '**/*.kt'
  - '**/*.swift'
  - '**/*.dart'
  - '**/*.c'
  - '**/*.cc'
  - '**/*.cpp'
  - '**/*.h'
  - '**/*.cs'
  - '**/*.php'
  - '**/*.sh'
  - '**/*.sql'
  - '**/*.vue'
  - '**/*.svelte'
---

# Code

This rule governs code in every stack; it loads once a session opens a code file. A stack pack's own lines add to it.

## Principles

In priority order; resolve conflicts top-down.

1. **Gall's Law.** Build one working thing at a time. "Complete" means the current unit works end to end, not that later phases are scaffolded.
2. **YAGNI.** Implement only what is needed now. YAGNI bounds *what* is built; the production bar governs *how well*.
3. **Unix Philosophy.** Small modules, one responsibility each, the fewest layers that solve the problem. Compose behavior from small pieces instead of inheritance hierarchies. An open-ended category (content, configuration, variants) is data read by a small interpreter; a closed one is plain code.
4. **DRY, after YAGNI.** Shared operations belong somewhere broadly reachable, but no shared helper is extracted for a single caller on speculation.

## Errors fail loudly

No error is swallowed in code you write or change: it is logged through the project's logger or raised; a hook that must not block reports on stderr and exits 0. Add no speculative handling. Trust internal code and framework guarantees, and validate at each system boundary on the side that enforces it: user input, external APIs, files, other processes. A user-facing service answers a user's mistake with a specific error saying what to fix and reserves a generic internal error for defects and infrastructure; a new path that normal use can make fail gets its own error. The stack packs give the language-specific forms.

## Craft

- **Shape.** A function that does several things is a short list of named steps, and the steps sit below it in the order they are called, so the file reads from top to bottom (where a name must be defined before it is used, the steps come first). Leave early instead of nesting. Names are full and carry the meaning. Prefer chained steps or a comprehension to a loop that builds a list, one level deep: a callback that itself maps, filters or groups becomes a named function, and so does a list built inside another call's arguments. Use a table instead of a long `if` chain, and a type that makes the wrong state impossible instead of a check. Keep files small, one subject each.
- **Repeat or share.** Write a few similar lines out again. Share a whole function as soon as a second file needs it.
- **Comments.** Write for a reader who never saw the old code. A comment says what the code cannot (a non-obvious why, a subtle constraint, a surprising trade-off). Keep history only when it guards a real regression. No tombstones: nothing describes removed or replaced behavior.
- **Nothing on speculation.** The default is no test, guard, lint, fallback, retry or setting. If it broke and someone would see it and fix it in minutes, add nothing. Add one only where the damage is real and quiet: money is wrong, data is lost, one customer sees another's, something goes out unapproved, or a number is false. Judge the pile, never the item: "it only takes 0.01 seconds" is how a proof comes to take twenty minutes.
- **Gates over prose.** When a defect that did real and quiet damage comes back, encode it as a lint rule, test, or merge-gating CI check rather than an instruction. Delete rules that police only style; keep the ones that catch such defects and the ones that hold Shape. Prefer strongly typed, explicit, convention-heavy, well-documented frameworks and generators over hand-written glue.
- **No backwards compatibility.** Delete stubs, dead code, and replaced paths outright.
- **Latest stable.** Use the latest stable version existing constraints allow, name the constraint that forces an older one, and verify versions rather than recall them.
- **Scripting.** Prefer Python (default for automation/CLIs), Rust (when <2 ms startup, CPU throughput, or a zero-runtime binary matters), or Lua (when scripting a Lua-embedded host) over Bash/sh once a script parses flags or structured data, uses arrays/maps, needs signal/error cleanup, needs unit tests, or grows past ~50 lines. Keep Bash/sh for thin fast-exit wrappers, straight-line native CLI checklists, bare no-runtime environments, and sourced shell functions that mutate the caller's `cwd` or env.
